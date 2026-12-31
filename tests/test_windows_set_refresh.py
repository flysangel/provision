"""以共用案例檢查 Windows 下載整包時舊複本的處理（contracts/shared-cases.md、research.md R15）。

執行 provision.ps1 download 的測試只在 Windows 執行；其他測試檢查案例檔與假的發佈內容能否在 Windows 使用。
"""

import contextlib
import ctypes
import hashlib
import json
import re
import subprocess
import sys
import tempfile
import unittest
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

from tests import support, windows_support
from tests.test_set_refresh import EXIT_CODES, STOP_GROUPS, load_cases
from tools import windows_scripts

VERSION = "1.2.0"
SET_NAME = "provision-windows"
ENTRY = "provision.ps1"
# download_fails 時讓它回應 404；依檔名排序時在中間，失敗前已下載了一部分
MISSING_FILE = "menu.json"
# 同時執行的 powershell.exe 不要太多，避免啟動時間超過時限
WORKERS = 4
FILE_ATTRIBUTE_HIDDEN = 2


def release_files(entry: str) -> dict[str, str]:
    """假的發佈內容；鍵是相對於 windows/ 的檔名，entry 是 provision.ps1 的內容。"""
    return {
        ENTRY: entry,
        "a.ps1": windows_support.script(f"'a {VERSION}'\n"),
        "flags.json": json.dumps(dict.fromkeys(windows_scripts.ITEMS, True), indent=2) + "\n",
        MISSING_FILE: json.dumps({"items": [{"name": "a", "title": "示範"}]}, ensure_ascii=False) + "\n",
    }


def entry_script(variables: dict[str, str]) -> str:
    """repo 的 provision.ps1，換入目前的共用區段與測試用的位置；BOM 與換行保持原樣。"""
    text = (support.REPO / "windows" / ENTRY).read_bytes().decode("utf-8")
    return windows_support.embed_common(text, variables)


def snapshot(directory: Path) -> dict[str, bytes | None]:
    """全部項目的相對路徑對應到內容（目錄為 None）。"""
    return {
        item.relative_to(directory).as_posix(): item.read_bytes() if item.is_file() else None
        for item in directory.rglob("*")
    }


def write_copy(target: Path, existing: dict) -> None:
    """依案例建立舊複本；manifest 沒有列 VERSION 時，補上未修改的 VERSION。

    在 Windows 另外把點開頭的檔案設為隱藏，「隱藏檔」的案例才符合 Windows 的意義。
    """

    def write(path: str, content: str) -> None:
        file = target.joinpath(*path.split("/"))
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content.encode())
        if sys.platform == "win32" and file.name.startswith("."):
            if not ctypes.windll.kernel32.SetFileAttributesW(str(file), FILE_ATTRIBUTE_HIDDEN):
                raise ctypes.WinError()

    target.mkdir()
    manifest, files = existing["manifest"], existing["files"]
    if manifest is not None and "VERSION" not in manifest:
        manifest = manifest | {"VERSION": "1.0.0\n指定\n"}
        files = files | {"VERSION": manifest["VERSION"]}
    for path, content in files.items():
        write(path, content)
    if manifest is not None:
        write(
            "SHA256SUMS",
            "".join(f"{hashlib.sha256(manifest[p].encode()).hexdigest()}  {p}\n" for p in sorted(manifest)),
        )


@dataclass
class Sandbox:
    """一個獨立的伺服器與工作目錄。"""

    server: windows_support.WindowsReleaseServer
    work: Path
    entry: Path  # 啟動的 provision.ps1，不在工作目錄內
    files: dict[str, str]  # 發佈的內容

    def download(self, *options: str, release: str | None = VERSION) -> subprocess.CompletedProcess:
        """release 是指定的發佈版本。"""
        version = [] if release is None else ["-Version", release]
        return windows_support.run_script(
            self.entry, ["download", *version, *options], server=self.server, cwd=self.work
        )


@contextlib.contextmanager
def sandbox(work_name: str = "work") -> Iterator[Sandbox]:
    with (
        windows_support.temporary_key(windows_support.SUPPORTED_SYSTEM) as key,
        tempfile.TemporaryDirectory() as directory,
        windows_support.WindowsReleaseServer() as server,
    ):
        root = Path(directory).resolve()
        work = root / work_name
        work.mkdir()
        files = release_files(
            entry_script(
                {
                    windows_support.SYSTEM_KEY: key,
                    windows_support.STATE_KEY: rf"{key}\state",
                    windows_support.STATE_DIRECTORY: str(root / "provision" / "state"),
                }
            )
        )
        server.publish(VERSION, files)
        # 啟動的檔案與該版內容相同
        entry = root / "launch" / ENTRY
        entry.parent.mkdir()
        entry.write_bytes(files[ENTRY].encode())
        yield Sandbox(server, work, entry, files)


def describe(process: subprocess.CompletedProcess) -> str:
    return f"結束碼：{process.returncode}\nstdout:\n{process.stdout}\nstderr:\n{process.stderr}"


@dataclass
class Outcome:
    process: subprocess.CompletedProcess
    before: dict
    after: dict
    entries: list[str]  # 結束時工作目錄的第一層項目
    requests: list[str]
    files: dict[str, str]


def run_case(case: dict) -> Outcome:
    with sandbox() as box:
        (box.work / "mine.txt").write_bytes(b"mine\n")
        if case["existing"] is not None:
            write_copy(box.work / SET_NAME, case["existing"])
        if case.get("download_fails"):
            box.server.remove(VERSION, MISSING_FILE)
        before = snapshot(box.work)
        process = box.download(*(["-Force"] if case["force"] else []))
        return Outcome(
            process,
            before,
            snapshot(box.work),
            sorted(item.name for item in box.work.iterdir()),
            list(box.server.requests),
            box.files,
        )


class SetAssertions(unittest.TestCase):
    def check_set(self, work: dict, published: dict[str, str], source: str) -> None:
        """work 是工作目錄的 snapshot；整包的內容必須與發佈版完全一致。"""
        prefix = f"{SET_NAME}/"
        files = {path.removeprefix(prefix): content for path, content in work.items() if path.startswith(prefix)}

        # 全部在同一層
        self.assertEqual(sorted(files), sorted([*published, "VERSION", "SHA256SUMS"]))
        for name, text in published.items():
            self.assertEqual(files[name], text.encode(), name)
        self.assertEqual(files["VERSION"], f"{VERSION}\n{source}\n".encode())

        sums = [line.split("  ", 1) for line in files["SHA256SUMS"].decode().splitlines()]
        self.assertEqual(sorted(path for _, path in sums), sorted([*published, "VERSION"]))
        for digest, path in sums:
            self.assertEqual(digest, hashlib.sha256(files[path]).hexdigest(), path)


@windows_support.powershell_only
class SetRefreshTest(SetAssertions):
    def test_cases(self) -> None:
        """執行全部共用案例。"""
        cases = load_cases()["cases"]
        with ThreadPoolExecutor(WORKERS) as pool:
            futures = [pool.submit(run_case, case) for case in cases]

        for case, future in zip(cases, futures):
            with self.subTest(name=case["name"]):
                self._check(case, future.result())

    def _check(self, case: dict, outcome: Outcome) -> None:
        process, expect = outcome.process, case["expect"]
        action = expect["action"]
        detail = describe(process)

        self.assertEqual(process.returncode, EXIT_CODES[action], detail)
        version_lines = [line for line in process.stdout.splitlines() if "版本：" in line]
        self.assertEqual(version_lines, [f"provision 版本：{VERSION}（指定）"], detail)

        # 工作目錄不留下 .provision-windows.* 暫存
        had_copy = case["existing"] is not None
        expected_entries = ["mine.txt"] + ([SET_NAME] if had_copy or action == "replace" else [])
        self.assertEqual(outcome.entries, sorted(expected_entries), detail)
        self.assertEqual(outcome.after["mine.txt"], outcome.before["mine.txt"], detail)

        if action == "replace":
            self.check_set(outcome.after, outcome.files, "指定")
            return
        self.assertEqual(outcome.after, outcome.before, detail)
        errors = [line for line in process.stderr.splitlines() if line.startswith("錯誤：")]
        self.assertTrue(errors, detail)
        if action == "stop":
            self.assertTrue(any(SET_NAME in line for line in errors), detail)
            listed = [f"  {label}：{path}" for key, label in STOP_GROUPS for path in expect[key]]
            prefixes = tuple(f"  {label}：" for _, label in STOP_GROUPS)
            self.assertEqual([line for line in process.stderr.splitlines() if line.startswith(prefixes)], listed, detail)
        else:
            # 確認失敗來自缺少的那個檔案
            self.assertIn(f"/raw/v{VERSION}/windows/{MISSING_FILE}", outcome.requests, detail)

    def test_work_path_with_space(self) -> None:
        """工作目錄的路徑含空白時，下載與換新都正常。"""
        with sandbox("my work 目錄") as box:
            for _ in range(2):
                process = box.download()
                self.assertEqual(process.returncode, 0, describe(process))
                self.check_set(snapshot(box.work), box.files, "指定")
                self.assertEqual([item.name for item in box.work.iterdir()], [SET_NAME])

    def test_automatic_source_is_stored(self) -> None:
        """沒有指定版本時，整包記錄「自動選」。"""
        with sandbox() as box:
            process = box.download(release=None)
            self.assertEqual(process.returncode, 0, describe(process))
            self.assertIn(f"provision 版本：{VERSION}（自動選）", process.stdout.splitlines())
            self.check_set(snapshot(box.work), box.files, "自動選")

    def test_tampered_content_keeps_old_copy(self) -> None:
        """校驗碼不符時以 4 結束，舊複本不變。"""
        with sandbox() as box:
            write_copy(box.work / SET_NAME, {"manifest": {"a.ps1": "old\n"}, "files": {"a.ps1": "old\n"}})
            box.server.tamper(VERSION, MISSING_FILE, "{}\n")
            before = snapshot(box.work)
            process = box.download()
            self.assertEqual(process.returncode, 4, describe(process))
            self.assertEqual(snapshot(box.work), before)
            self.assertEqual([item.name for item in box.work.iterdir()], [SET_NAME])


class WindowsCaseFileTest(unittest.TestCase):
    """不需要 PowerShell；格式本身由 tests/test_set_refresh.py 檢查。"""

    def test_case_paths_are_valid_on_windows(self) -> None:
        """案例的檔名都能在 Windows 建立，而且只有大小寫不同的路徑不會互相覆蓋。"""
        reserved = re.compile(r"(?i)(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?")
        for case in load_cases()["cases"]:
            existing = case["existing"]
            if existing is None:
                continue
            with self.subTest(name=case["name"]):
                paths = set(existing["files"]) | set(existing["manifest"] or {})
                for path in paths:
                    for part in path.split("/"):
                        self.assertNotRegex(part, r'[<>:"\\|?*\x00-\x1f]|[. ]$|^$', path)
                        self.assertIsNone(reserved.fullmatch(part), path)
                self.assertEqual(len({path.casefold() for path in paths}), len(paths))

    def test_old_copy_is_written_unchanged(self) -> None:
        """舊複本的內容照案例寫入，換行不轉換。"""
        for case in load_cases()["cases"]:
            existing = case["existing"]
            if existing is None:
                continue
            with self.subTest(name=case["name"]), tempfile.TemporaryDirectory() as directory:
                target = Path(directory) / SET_NAME
                write_copy(target, existing)
                written = {path: content for path, content in snapshot(target).items() if content is not None}
                for path, content in existing["files"].items():
                    self.assertEqual(written.pop(path), content.encode(), path)
                # 其餘只有補上的 VERSION 與清單
                extra = set() if existing["manifest"] is None else {"SHA256SUMS"}
                if existing["manifest"] is not None and "VERSION" not in existing["manifest"]:
                    extra.add("VERSION")
                self.assertEqual(set(written), extra)


class FakeReleaseTest(unittest.TestCase):
    """假的發佈內容；不讀取 windows/provision.ps1。"""

    def test_release_files_format(self) -> None:
        """檔名符合發佈的規則，腳本有 BOM、換行是 LF，JSON 可解讀。"""
        files = release_files(windows_support.script("'入口'\n"))
        self.assertIn(ENTRY, files)
        self.assertIn(MISSING_FILE, files)
        # MISSING_FILE 之前要有其他檔案，才是下載中途失敗
        self.assertGreater(sorted(files).index(MISSING_FILE), 0)
        for name, text in files.items():
            with self.subTest(name):
                self.assertRegex(name, r"\A[A-Za-z0-9][A-Za-z0-9._-]*\Z")
                self.assertNotIn("\r", text)
                if name.endswith(".ps1"):
                    self.assertTrue(text.startswith(windows_support.BOM))
                    self.assertIsNotNone(windows_scripts.common_section(text))
                else:
                    self.assertIsInstance(json.loads(text), dict)


if __name__ == "__main__":
    unittest.main()
