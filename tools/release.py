"""計算受影響的腳本、核對並發佈（contracts/tools-cli.md「release」、research.md R15、R17；Windows 見 006 的 R14）。

Linux 腳本的識別字相對於 linux/，Windows 是完整的 windows/<名稱>.ps1，兩者不會相同。
"""

import argparse
import io
import json
import re
import subprocess
import sys
import tarfile
import tempfile
from dataclasses import dataclass
from pathlib import Path

from tools import check, records, scripts, windows_scripts
from tools.scripts import ROOT, Script, ScriptError

REPOSITORY = "flysangel/provision"  # 與 linux/run.sh 的預設網址一致
JOBS = ("check", "windows")  # 發佈前必須成功的工作，與 .github/workflows/check.yml 一致
_VERSION = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")


class ReleaseError(Exception):
    """無法繼續核對或發佈。"""


@dataclass(frozen=True)
class Impact:
    """與上一版比對的結果。"""

    changed: dict[str, str]  # 腳本對應到 新增、修改或移除
    affected: list[str]  # 目前存在且指紋不同的腳本


def parse_version(text: str) -> tuple[int, int, int] | None:
    match = _VERSION.fullmatch(text)
    return (int(match[1]), int(match[2]), int(match[3])) if match else None


def _execute(root: Path, *command: str) -> bytes:
    try:
        result = subprocess.run(command, cwd=root, stdin=subprocess.DEVNULL, capture_output=True)
    except OSError as error:
        raise ReleaseError(f"無法執行 {command[0]}：{error.strerror}") from error
    if result.returncode != 0:
        message = result.stderr.decode("utf-8", "replace").strip()
        raise ReleaseError(f"{' '.join(command[:3])} 失敗：{message}")
    return result.stdout


def _text(root: Path, *command: str) -> str:
    return _execute(root, *command).decode("utf-8", "replace").strip()


def previous_version(root: Path) -> str | None:
    """最新的已發佈版本；沒有發佈過時為 None，無法得知時丟出 ReleaseError。"""
    try:
        releases = json.loads(_execute(root, "gh", "api", f"repos/{REPOSITORY}/releases?per_page=100"))
        if not any(not release["draft"] and not release["prerelease"] for release in releases):
            return None
        tag = json.loads(_execute(root, "gh", "api", f"repos/{REPOSITORY}/releases/latest"))["tag_name"]
    except (ValueError, KeyError, TypeError) as error:
        raise ReleaseError("無法得知上一版：GitHub 的回應不是預期的格式") from error
    version = tag.removeprefix("v")
    if not tag.startswith("v") or parse_version(version) is None:
        raise ReleaseError(f"無法得知上一版：最新 Release 的 tag 不是 vX.Y.Z：{tag}")
    return version


def _export(root: Path, commit: str, target: Path) -> None:
    """把某個 commit 的 linux/、cases/ 與 windows/ 解開到 target；沒有後兩者時視為沒有案例或 Windows 腳本。"""
    # git archive 遇到不存在的路徑會失敗，所以先查詢
    optional = _text(root, "git", "ls-tree", "--name-only", commit, "cases", "windows").splitlines()
    with tarfile.open(fileobj=io.BytesIO(_execute(root, "git", "archive", commit, "linux", *optional))) as archive:
        archive.extractall(target, filter="data")


def _content(root: Path, path: str) -> bytes | None:
    file = root / "linux" / path
    return file.read_bytes() if file.is_file() else None


def compare(root: Path, current: dict[str, Script], previous: Path | None) -> Impact:
    """與上一版的內容比對；previous 為 None 表示第一次發佈，全部視為有改動。"""
    if previous is None:
        return Impact(dict.fromkeys(current, "新增"), list(current))
    # 舊版可能不符合現在的規則，所以不要求沒有問題
    old, _ = scripts.scan(previous)
    changed = {}
    for path in sorted(current.keys() | old.keys()):
        if path not in old:
            changed[path] = "新增"
        elif path not in current:
            changed[path] = "移除"
        elif _content(root, path) != _content(previous, path):
            changed[path] = "修改"

    def old_fingerprint(path: str) -> str | None:
        try:
            return scripts.fingerprint(previous, old, path)
        except OSError:
            return None

    affected = [path for path in current if scripts.fingerprint(root, current, path) != old_fingerprint(path)]
    return Impact(changed, affected)


def _compare_windows(root: Path, names: list[str], previous: Path | None) -> Impact:
    """與 compare 相同，對象是 windows/ 的腳本；只需要名稱，所以舊版的檔頭不符合現在的規則也能比對。"""
    old = windows_scripts.script_names(previous) if previous else []
    changed, affected = {}, []
    for name in sorted({*names, *old}):
        path = windows_scripts.script_path(name)
        if name not in names:
            changed[path] = "移除"
            continue
        if previous is None or name not in old:
            changed[path] = "新增"
            affected.append(path)
            continue
        if (root / path).read_bytes() != (previous / path).read_bytes():
            changed[path] = "修改"
        if windows_scripts.fingerprint(root, name) != windows_scripts.fingerprint(previous, name):
            affected.append(path)
    return Impact(changed, affected)


def _compare_all(root: Path, current: dict[str, Script], windows: list[str], previous: Path | None) -> Impact:
    linux = compare(root, current, previous)
    other = _compare_windows(root, windows, previous)
    return Impact(linux.changed | other.changed, linux.affected + other.affected)


def _impact(root: Path, current: dict[str, Script], windows: list[str], version: str | None) -> Impact:
    if version is None:
        return _compare_all(root, current, windows, None)
    # 直接取 origin 的 tag，不使用也不改動本機的 tag
    _execute(root, "git", "fetch", "--quiet", "--no-tags", "origin", f"refs/tags/v{version}")
    commit = _text(root, "git", "rev-parse", "FETCH_HEAD^{commit}")
    with tempfile.TemporaryDirectory(prefix="provision-previous-") as directory:
        _export(root, commit, Path(directory))
        return _compare_all(root, current, windows, Path(directory))


def _version_problems(root: Path, version: str, previous: str | None, breaking: list[str]) -> list[str]:
    new = parse_version(version)
    assert new
    problems = []
    if any(not text.strip() for text in breaking):
        problems.append("--breaking 的說明不能是空的")
    if previous is not None:
        old = parse_version(previous)
        assert old
        if new <= old:
            problems.append(f"版本 {version} 必須大於上一版 {previous}")
        elif breaking and old[0] >= 1 and new[0] == old[0]:
            problems.append(f"上一版是 {previous}，有不相容的改動時必須升主版號，例如 {old[0] + 1}.0.0")
    if _text(root, "git", "ls-remote", "origin", f"refs/tags/v{version}"):
        problems.append(f"tag v{version} 已經存在")
    return problems


def _tree_problems(root: Path) -> list[str]:
    problems = []
    if _text(root, "git", "status", "--porcelain"):
        problems.append("工作目錄有未提交的改動")
    _execute(root, "git", "fetch", "--quiet", "--no-tags", "origin", "refs/heads/main")
    if _text(root, "git", "rev-parse", "HEAD") != _text(root, "git", "rev-parse", "FETCH_HEAD"):
        problems.append("HEAD 不等於 origin/main")
    return problems


def _check_runs(root: Path, commit: str) -> list[dict]:
    """commit 的全部 check runs；逐頁取得，不使用 gh 的 --paginate，因為它會輸出多個 JSON。"""
    runs: list[dict] = []
    page = 1
    while True:
        query = f"per_page=100&filter=latest&page={page}"
        data = json.loads(_execute(root, "gh", "api", f"repos/{REPOSITORY}/commits/{commit}/check-runs?{query}"))
        runs += data["check_runs"]
        if len(runs) >= data["total_count"]:
            return runs
        if not data["check_runs"]:
            raise ValueError("筆數少於 total_count")
        page += 1


def _job_problems(root: Path) -> list[str]:
    """HEAD 的 JOBS 都必須由 GitHub Actions 完成且成功；同名有多筆時全部都要成功。"""
    problems = []
    try:
        runs = _check_runs(root, _text(root, "git", "rev-parse", "HEAD"))
        for job in JOBS:
            found = [run for run in runs if run["name"] == job]
            # app 可能是 null；其他 app 回報的同名結果不算
            found = [run for run in found if run["app"] and run["app"]["slug"] == "github-actions"]
            states = [(run["status"], run["conclusion"]) for run in found]
            failed = ["、".join(filter(None, state)) for state in states if state != ("completed", "success")]
            for state in failed if found else ["沒有執行"]:
                problems.append(f"GitHub Actions 工作沒有成功：{job}（{state}）")
    except (ValueError, KeyError, TypeError) as error:
        raise ReleaseError("無法得知 GitHub Actions 的結果：GitHub 的回應不是預期的格式") from error
    return problems


def _windows_record_problems(root: Path, affected: list[str]) -> list[str]:
    paths = {windows_scripts.script_path(name): name for name in windows_scripts.script_names(root)}
    problems = []
    for path in affected:
        if path not in paths:
            continue
        fingerprint = windows_scripts.fingerprint(root, paths[path])
        for platform in windows_scripts.load_platforms(root):
            if reason := records.missing_reason(root, path, "vm", platform, fingerprint):
                problems.append(f"缺少紀錄：{path} vm {platform}（{reason}）")
    return problems


def _record_problems(root: Path, current: dict[str, Script], affected: list[str]) -> list[str]:
    problems = []
    for path in affected:
        if path not in current:
            continue  # Windows 腳本由 _windows_record_problems 核對
        script = current[path]
        fingerprint = scripts.fingerprint(root, current, path)
        platforms = [name for name in scripts.supported_platforms(root) if name.startswith(f"{script.distro}-")]
        for environment in script.environments:
            for platform in platforms:
                if reason := records.missing_reason(root, path, environment, platform, fingerprint):
                    problems.append(f"缺少紀錄：{path} {environment} {platform}（{reason}）")
    return problems


def _list(items: list[str]) -> str:
    return "".join(f"- {item}\n" for item in items) or "沒有。\n"


def _windows_name(platform: str) -> str:
    """windows-10-22h2 顯示為 Windows 10 22H2。"""
    return " ".join(part.upper() if part[0].isdigit() else part.capitalize() for part in platform.split("-"))


def notes(root: Path, impact: Impact, breaking: list[str]) -> str:
    """Release 的說明。"""
    supported: dict[str, list[str]] = {}
    for platform in scripts.supported_platforms(root):
        distro, _, version = platform.partition("-")
        supported.setdefault(distro.capitalize(), []).append(version)
    systems = [f"{distro} {'、'.join(versions)}" for distro, versions in supported.items()]
    remark = ""
    if windows_scripts.script_names(root):
        platforms = windows_scripts.load_platforms(root)
        systems += [f"{_windows_name(name)}：實測版次為 {image['edition']}" for name, image in platforms.items()]
        remark = "\n每個 Windows 版本只以列出的版次（評估版映像）實測，其他支援的版次沒有逐一實測。\n"
    sections = {
        "有改動的腳本": [f"`{path}`（{kind}）" for path, kind in impact.changed.items()],
        "因串接、共用檔案或案例定義而受影響的腳本": [f"`{path}`" for path in impact.affected if path not in impact.changed],
        "不相容之處": [" ".join(text.split()) for text in breaking],
        "支援的系統版本（x86-64）": systems,
    }
    return "\n".join(f"## {title}\n\n{_list(items)}" for title, items in sections.items()) + remark


def _publish(root: Path, version: str, text: str) -> None:
    commit = _text(root, "git", "rev-parse", "HEAD")
    with tempfile.TemporaryDirectory(prefix="provision-release-") as directory:
        target = Path(directory)
        # 附件由 commit 產生，不含沒有納入版本控制的檔案
        _export(root, commit, target)
        # linux/run.sh 只讀 linux/ 開頭的行，加上 windows/ 不影響它
        (target / "SHA256SUMS").write_bytes((scripts.manifest(target) + windows_scripts.manifest(target)).encode())
        (target / "notes.md").write_bytes(text.encode())
        command = ["gh", "release", "create", f"v{version}", "--repo", REPOSITORY, "--target", commit]
        command += ["--title", f"v{version}", "--notes-file", str(target / "notes.md"), "--latest"]
        assets = ["linux/run.sh", "SHA256SUMS", *windows_scripts.release_assets(target)]
        _execute(root, *command, *(str(target / file) for file in assets))


def _error(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def _refuse(problems: list[str]) -> int:
    for problem in problems:
        print(problem)
    _error("拒絕發佈")
    return 1


def _release(args: argparse.Namespace, root: Path) -> int:
    # 1. 版本
    if parse_version(args.version) is None:
        return _refuse([f"版本格式必須是 X.Y.Z：{args.version}"])
    previous = previous_version(root)
    if problems := _version_problems(root, args.version, previous, args.breaking):
        return _refuse(problems)
    # 2. 發佈的內容與核對的內容相同
    if problems := _tree_problems(root):
        return _refuse(problems)
    # 3. 離線檢查
    if problems := check.run(root):
        return _refuse([str(problem) for problem in problems])
    # 4. HEAD 的 GitHub Actions 工作
    if problems := _job_problems(root):
        return _refuse(problems)
    # 5. 受影響腳本的紀錄
    current = scripts.load(root)
    impact = _impact(root, current, list(windows_scripts.load(root)), previous)
    problems = _record_problems(root, current, impact.affected) + _windows_record_problems(root, impact.affected)
    if problems:
        return _refuse(problems)

    text = notes(root, impact, args.breaking)
    print(f"核對通過：{args.version}（上一版：{previous or '沒有'}）\n\n{text}", flush=True)
    if args.dry_run:
        print("只核對，沒有發佈")
        return 0
    _publish(root, args.version, text)
    print(f"已發佈 v{args.version}")
    return 0


def _affected(args: argparse.Namespace, root: Path) -> int:
    current = scripts.load(root)
    windows = list(windows_scripts.load(root))
    previous = previous_version(root)
    impact = _impact(root, current, windows, previous)
    print(f"上一版：{previous or '沒有'}")
    for path, kind in impact.changed.items():
        print(f"有改動：{path}（{kind}）")
    for path in impact.affected:
        print(f"受影響：{path}")
    if not impact.changed and not impact.affected:
        print("沒有受影響的腳本")
    return 0


def _guard(command, args: argparse.Namespace, root: Path) -> int:
    try:
        return command(args, root)
    except (ReleaseError, ScriptError) as error:
        _error(f"錯誤：{error}")
        return 1


def main(args: argparse.Namespace, root: Path = ROOT) -> int:
    return _guard(_release, args, root)


def affected_main(args: argparse.Namespace, root: Path = ROOT) -> int:
    return _guard(_affected, args, root)
