"""離線檢查：檢查完全部檔案才結束（contracts/script-contract.md「離線檢查的規則」）。

Windows 的規則在 tools/windows_check.py，已包含 cases/windows/ 的案例檔；不檢查 PowerShell 語法。
"""

import argparse
import os
import re
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from tools import cases, index, windows_check
from tools.scripts import (
    DISTROS,
    ROOT,
    VERIFY_SUFFIX,
    Problem,
    Script,
    ScriptError,
    _library_loads,
    load_platforms,
    scan,
    script_paths,
    supported_platforms,
    verify_path,
)

SHEBANG = "#!/usr/bin/env bash"
STRICT = "set -euo pipefail"
LOAD_COMMON = '. "$(dirname "$0")/../lib/common.sh"'
ENTRY = "linux/run.sh"

_ALLOWED = re.compile(rf"linux/(run\.sh|lib/[^/]+\.sh|({'|'.join(DISTROS)})/([^/]+\.sh|index\.tsv))")
_FINDING = re.compile(r"(.+?):(\d+):\d+: \w+: (.*) \[(SC\d+)\]")
_LOADS_COMMON = re.compile(r"(?:^|[\s;&|(])(?:\.|source)\s.*common\.sh")


def _execute(root: Path, *command: str) -> subprocess.CompletedProcess:
    # 固定語系，輸出才不隨機器改變；SHELLCHECK_OPTS 會改變檢查的範圍
    env = {name: value for name, value in os.environ.items() if name != "SHELLCHECK_OPTS"}
    return subprocess.run(
        command,
        cwd=root,
        env=env | {"LC_ALL": "C.UTF-8"},
        stdin=subprocess.DEVNULL,
        capture_output=True,
        encoding="utf-8",
        errors="replace",
    )


def _failure(result: subprocess.CompletedProcess, file: str = "") -> str:
    """stderr 的第一行，去掉開頭重複的檔名。"""
    lines = [line.strip() for line in result.stderr.splitlines() if line.strip()]
    return lines[0].removeprefix(f"{file}: ") if lines else f"{result.args[0]} 的結束碼為 {result.returncode}"


def _syntax(root: Path, shell: str, file: str) -> list[Problem]:
    result = _execute(root, shell, "-n", file)
    return [Problem(file, "syntax", f"{shell} -n：{_failure(result, file)}")] if result.returncode else []


def _lint(root: Path, files: list[str]) -> list[Problem]:
    # SC1091 只表示沒有跟隨 lib/ 函式檔的動態路徑
    result = _execute(root, "shellcheck", "--exclude=SC1091", "--format=gcc", *files)
    matches = filter(None, map(_FINDING.fullmatch, result.stdout.splitlines()))
    problems = [Problem(m[1], "lint", f"第 {m[2]} 行：{m[3]}（{m[4]}）") for m in matches]
    # 結束碼 1 是有發現；其他非 0 是 ShellCheck 本身失敗
    if result.returncode > 1 or result.returncode < 0 or (result.returncode and not problems):
        problems.append(Problem("linux", "lint", f"ShellCheck 執行失敗：{_failure(result)}"))
    return problems


def _format(root: Path, file: str) -> list[Problem]:
    result = _execute(root, "shfmt", "-i", "2", "-d", file)
    if result.stdout.strip():
        return [Problem(file, "format", "格式不符，請執行 shfmt -i 2 -w")]
    return [Problem(file, "format", _failure(result, file))] if result.returncode else []


def _external(root: Path, files: list[str]) -> list[Problem]:
    """syntax、lint 與 format；語法錯誤的檔案不再檢查後兩項。"""
    commands = {"bash": "syntax", "sh": "syntax", "shellcheck": "lint", "shfmt": "format"}
    missing = {name for name in commands if not shutil.which(name)}
    problems = [Problem("linux", commands[name], f"找不到命令：{name}") for name in missing]

    checks = [("bash", file) for file in files] + [("sh", file) for file in files if file == ENTRY]
    with ThreadPoolExecutor(max_workers=os.cpu_count()) as pool:
        pending = [pool.submit(_syntax, root, *check) for check in checks if check[0] not in missing]
        syntax = [problem for future in pending for problem in future.result()]
        failed = {problem.file for problem in syntax}
        valid = [file for file in files if file not in failed]
        pending = []
        if valid and "shellcheck" not in missing:
            pending.append(pool.submit(_lint, root, valid))
        if "shfmt" not in missing:
            pending += [pool.submit(_format, root, file) for file in valid]
        return problems + syntax + [problem for future in pending for problem in future.result()]


def _extension(files: list[str]) -> list[Problem]:
    return [
        Problem(file, "extension", "不支援這個位置的腳本" if file.endswith(".sh") else "副檔名必須是 .sh")
        for file in files
        if not _ALLOWED.fullmatch(file)
    ]


def _lines(root: Path, file: str) -> list[str]:
    return (root / file).read_text(encoding="utf-8", errors="replace").splitlines()


def _script(root: Path, file: str) -> list[Problem]:
    body = _lines(root, file)[1:]
    while body and body[0].startswith("# provision:"):
        body.pop(0)
    if body[:2] == [STRICT, LOAD_COMMON]:
        return []
    return [Problem(file, "strict-mode", f"檔頭之後的兩行必須依序是 {STRICT} 與 {LOAD_COMMON}")]


def _verify_script(root: Path, file: str) -> list[Problem]:
    problems: list[Problem] = []
    lines = _lines(root, file)
    code = [line for line in lines if line.strip() and not line.lstrip().startswith("#")]
    if lines[:1] != [SHEBANG]:
        problems.append(Problem(file, "strict-mode", f"第一行必須是 {SHEBANG}"))
    if code[:1] != [STRICT]:
        problems.append(Problem(file, "strict-mode", f"第一個指令必須是 {STRICT}"))
    # 驗證必須獨立於受測的程式
    if any(_LOADS_COMMON.search(line) or _library_loads(line) for line in code):
        problems.append(Problem(file, "declaration", "驗證腳本不能載入 lib/ 的函式檔"))
    return problems


def _pairs(root: Path) -> list[Problem]:
    """strict-mode、verify-missing，以及驗證腳本的 declaration。"""
    problems: list[Problem] = []
    scripts = {f"linux/{path}" for path in script_paths(root)}
    verifies = {
        file.relative_to(root).as_posix()
        for distro in DISTROS
        for file in (root / "linux" / distro).glob(f"*{VERIFY_SUFFIX}")
    }
    for file in scripts:
        problems += _script(root, file)
        if verify_path(file) not in verifies:
            problems.append(Problem(file, "verify-missing", f"沒有驗證腳本 {verify_path(file)}"))
    for file in verifies:
        problems += _verify_script(root, file)
        script = file.removesuffix(VERIFY_SUFFIX) + ".sh"
        if script not in scripts:
            problems.append(Problem(file, "verify-missing", f"沒有對應的腳本 {script}"))
    return problems


def _platforms(root: Path) -> list[Problem]:
    problems: list[Problem] = []

    def bad(file: str, reason: str) -> None:
        problems.append(Problem(file, "platforms", reason))

    supported: set[str] = set()
    try:
        supported = set(supported_platforms(root))
        if not supported:
            bad(ENTRY, "沒有 SUPPORTED_PLATFORMS 清單")
    except FileNotFoundError:
        bad(ENTRY, "檔案不存在")
    except (OSError, ValueError):
        bad(ENTRY, "無法讀取")

    file = "tools/platforms.json"
    try:
        tested = set(load_platforms(root).keys())
    except FileNotFoundError:
        bad(file, "檔案不存在")
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        bad(file, "無法讀取，或內容不是有效的 JSON 與 platforms 物件")
    else:
        if supported:
            for name in supported - tested:
                bad(ENTRY, f"{file} 沒有 {name}")
            for name in tested - supported:
                bad(ENTRY, f"SUPPORTED_PLATFORMS 沒有 {name}")
    return problems


def _valid_cases(root: Path, path: str) -> bool:
    try:
        cases.load(root, path)
    except ScriptError:
        return False
    return True


def _cases(root: Path, scripts: dict[str, Script], undeclared: set[str]) -> list[Problem]:
    """案例定義的問題；undeclared 是宣告有問題的腳本，只檢查案例檔本身的內容。"""
    try:
        if not supported_platforms(root):
            return []
    except (OSError, ValueError):
        # 沒有支援清單就無法比對系統版本；原因由 platforms 回報
        return []
    # 內容有效的案例檔只剩下與宣告比對的問題
    ignored = {cases.case_path(path) for path in undeclared if _valid_cases(root, path)}
    return [problem for problem in cases.problems(root, scripts) if problem.file not in ignored]


def _files(root: Path, directory: str) -> list[str]:
    """目錄內的全部檔案，路徑相對於 repo；目錄不存在時為空。"""
    return [
        path.relative_to(root).as_posix()
        for path in (root / directory).rglob("*")
        if path.is_symlink() or not path.is_dir()
    ]


def run(root: Path) -> list[Problem]:
    """全部問題，依檔案、代號與原因排序且不重複。"""
    files = _files(root, "linux")
    scripts, problems = scan(root)
    undeclared = {p.file.removeprefix("linux/") for p in problems if p.code in ("declaration", "image-build")}
    problems += _cases(root, scripts, undeclared)
    # 宣告有問題時算不出正確的索引
    if not undeclared:
        problems += [
            Problem(path, "index", "不是最新的，請執行 uv run python -m tools index")
            for path in index.stale(root, scripts)
        ]
    problems += _extension(files) + _pairs(root) + _platforms(root)
    shell = [file for file in files + _files(root, "cases") if file.endswith(".sh")]
    problems += _external(root, sorted(shell))
    problems += windows_check.check(root)
    return sorted(set(problems))


def main(args: argparse.Namespace, root: Path = ROOT) -> int:
    problems = run(root)
    for problem in problems:
        print(problem)
    print(f"離線檢查未通過：{len(problems)} 個問題" if problems else "離線檢查通過（不含 PowerShell 語法）")
    return 1 if problems else 0
