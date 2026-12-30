"""驗證工具的自我檢查：以已知結果的示範案例執行真正的檢查與判定（contracts/tools-cli.md「selftest」）。"""

import argparse
import contextlib
import io
import json
import shutil
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from tools import check, index, judge, records, windows_judge, windows_scripts
from tools.cases import case_path, setup_path
from tools.environments import Deadline
from tools.environments.local import Local
from tools.scripts import ROOT, load, load_platforms, scan, verify_path

FIXTURES = "tests/fixtures/selftest"
PLATFORM = "ubuntu-24.04"
WINDOWS_PLATFORM = "windows-server-2025"


class _WindowsSession:
    """假的 Windows 工作階段：只有一個設定值，不執行 PowerShell。

    fault 指定腳本的錯誤：restore-partial 還原不完整，reapply-changes 再套用時改變狀態，
    no-skip 沒有套用卻不標明略過；空字串是正確的腳本。
    """

    def __init__(self, fault: str):
        self._fault = fault
        self._value = "原值"
        self._saved: str | None = None  # 套用前的值；沒有套用時為 None

    def run(self, path: str, args: list[str], via: str = "serial") -> tuple[int, str]:
        if path.endswith(".setup.ps1") or path.endswith(".change.ps1"):
            self._value = path
            return 0, ""
        if path.endswith(windows_scripts.VERIFY_SUFFIX):
            return 0, f"state: value={self._value}\n"
        return 0, self._apply() if args == ["apply"] else self._restore()

    def _apply(self) -> str:
        if self._saved is None:
            self._saved, self._value = self._value, "套用"
            return "成功：已套用\n"
        if self._fault == "reapply-changes":
            self._value += "+"
        return "略過：已經是預期狀態\n"

    def _restore(self) -> str:
        if self._saved is None:
            return "成功：已還原\n" if self._fault == "no-skip" else "略過：沒有套用過\n"
        self._value = "預設值" if self._fault == "restore-partial" else self._saved
        self._saved = None
        return "成功：已還原\n"

    def reboot(self) -> None:
        pass

    def delete_record(self, item: str) -> None:
        pass

    def remote_login_check(self) -> bool:
        return True


class _WindowsMachine:
    """tools/windows_judge.py 使用的環境；每個案例都是全新的假工作階段。"""

    def __init__(self, fault: str):
        self._fault = fault

    def missing_tools(self, platforms: list[str] | None = None) -> list[str]:
        return []

    def base_problem(self, platform: str) -> str | None:
        return None

    def image(self, platform: str) -> str:
        return ""

    def open_session(self, root: Path, platform: str, stage: Path, deadline: Deadline):
        return contextlib.nullcontext(_WindowsSession(self._fault))


def _cases(fixtures: Path) -> list[dict]:
    """讀取 cases.json；沒有案例或名稱重複時丟出 ValueError。"""
    cases = json.loads((fixtures / "cases.json").read_text(encoding="utf-8"))["cases"]
    names = {case["name"] for case in cases}
    if not cases or len(names) != len(cases):
        raise ValueError("沒有案例，或案例的名稱重複")
    return cases


def _install(root: Path, fixtures: Path, name: str | None, target: Path) -> None:
    """組成只有一支 Linux 示範腳本的 repo，其餘檔案都是真正的內容，含全部 Windows 檔案。"""
    shutil.copytree(root / "linux" / "lib", target / "linux" / "lib")
    shutil.copy(root / "linux" / "run.sh", target / "linux" / "run.sh")
    (target / "tools").mkdir()
    shutil.copy(root / "tools" / "platforms.json", target / "tools" / "platforms.json")
    shutil.copytree(root / "windows", target / "windows")
    shutil.copytree(root / "cases" / "windows", target / "cases" / "windows")
    shutil.copy(root / windows_scripts.PLATFORMS, target / windows_scripts.PLATFORMS)
    if name is None:
        return
    (target / "linux" / "ubuntu").mkdir()
    shutil.copy(fixtures / f"{name}.sh", target / "linux" / "ubuntu")
    # verify-missing 的案例沒有驗證腳本
    verify = fixtures / verify_path(f"{name}.sh")
    if verify.exists():
        shutil.copy(verify, target / "linux" / "ubuntu")
    # 只有多案例的示範有案例檔與前置腳本
    for source, destination in ((f"{name}.json", case_path), (f"{name}.setup.sh", setup_path)):
        if (fixtures / source).exists():
            file = target / destination(f"ubuntu/{name}.sh")
            file.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(fixtures / source, file)


def _describe(outcome: dict) -> str:
    """判定結果或規則代號的文字；預期與實際以這段文字比較。"""
    if "codes" in outcome:
        return "、".join(sorted(outcome["codes"])) or "沒有問題"
    reason = f"（{outcome['reason']}）" if outcome["reason"] else ""
    return records.LABELS[outcome["result"]] + reason


def _judge(root: Path, case: dict) -> dict:
    environment = Local(case.get("environment", "container"), tuple(case.get("missing", ())))
    spec = load_platforms(root)[PLATFORM]
    path = f"ubuntu/{case['script']}.sh"
    record = judge.judge(root, load(root), path, PLATFORM, spec, environment, case.get("timeout"))
    return {"result": record.result, "reason": record.reason}


def _judge_windows(root: Path, case: dict) -> dict:
    """案例的 script 是真正的項目名稱，使用它的案例檔。"""
    record = windows_judge.judge(root, case["script"], WINDOWS_PLATFORM, _WindowsMachine(case["fault"]))
    return {"result": record.result, "reason": record.reason}


def _check(root: Path, case: dict) -> dict:
    # 不使用 index.main：library 有問題時它不產生索引，結果會多出 index
    for name, content in index.render(scan(root)[0], root).items():
        file = root / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content.encode())
    return {"codes": {problem.code for problem in check.run(root)}}


def _mismatch(root: Path, fixtures: Path, case: dict) -> str:
    """執行一個案例；符合預期時為空字串。"""
    expected = "有效的案例"
    try:
        execute = {"judge": _judge, "check": _check, "windows": _judge_windows}[case["kind"]]
        expected = _describe(case["expect"])
        with tempfile.TemporaryDirectory(prefix="provision-selftest-") as directory:
            target = Path(directory)
            # Windows 的案例不使用 Linux 的示範腳本
            _install(root, fixtures, case["script"] if case["kind"] != "windows" else None, target)
            actual = _describe(execute(target, case))
    except Exception as error:
        actual = f"{type(error).__name__}: {error}"
    return "" if actual == expected else f"{case['name']}：預期 {expected}，實際 {actual}"


def run(root: Path = ROOT, fixtures: Path | None = None) -> list[str]:
    """與預期不同的案例，依 cases.json 的順序。"""
    fixtures = fixtures or root / FIXTURES
    try:
        cases = _cases(fixtures)
    except (OSError, ValueError, KeyError, TypeError) as error:
        return [f"cases.json：預期 有效的案例清單，實際 {type(error).__name__}: {error}"]
    # 重新導向影響整個程序，所以包住全部案例，不在各執行緒內進行
    output = io.StringIO()
    with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output), ThreadPoolExecutor() as pool:
        return list(filter(None, pool.map(lambda case: _mismatch(root, fixtures, case), cases)))


def main(args: argparse.Namespace, root: Path = ROOT) -> int:
    mismatches = run(root)
    for mismatch in mismatches:
        print(mismatch)
    if mismatches:
        print(f"自我檢查未通過：{len(mismatches)} 個案例")
        return 1
    print(f"自我檢查通過：{len(_cases(root / FIXTURES))} 個案例")
    return 0
