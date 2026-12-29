"""以共用案例檢查下載整組時舊複本的處理（contracts/shared-cases.md）。"""

import hashlib
import json
import stat
import subprocess
import tempfile
import unittest
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

from tests import support

CASE_FILE = support.REPO / "tests" / "cases" / "set-refresh.json"
EXIT_CODES = {"replace": 0, "stop": 5, "fail": 4}
STOP_GROUPS = (("modified", "修改"), ("missing", "缺少"), ("extra", "多出"))
STOP_HEADER = "錯誤：provision-ubuntu 有修改過或多出的檔案，加上 --force 才會覆蓋："
VERSION = "1.2.0"
SET_NAME = "provision-ubuntu"
FILES = support.release_files(
    {
        "ubuntu/a.sh": support.script(f'echo "a {VERSION}"'),
        "ubuntu/chain.sh": support.script(f'provision_run ubuntu/a.sh\necho "chain {VERSION}"'),
        "ubuntu/index.tsv": "path\n",
        "alpine/other.sh": support.script('echo "other"'),
        "alpine/index.tsv": "path\n",
    }
)


def set_files(distro: str) -> dict[str, bytes]:
    """下載的整組應有的發佈內容（不含 VERSION 與 SHA256SUMS）。"""
    return {
        path: text.encode()
        for path, text in FILES.items()
        if path == "run.sh" or path.startswith(("lib/", f"{distro}/"))
    }


def load_cases() -> dict:
    return json.loads(CASE_FILE.read_text(encoding="utf-8"))


def snapshot(directory: Path) -> dict[str, tuple[bytes | None, int]]:
    """全部項目的相對路徑對應到內容（目錄為 None）與權限。"""
    return {
        item.relative_to(directory).as_posix(): (
            item.read_bytes() if item.is_file() else None,
            stat.S_IMODE(item.stat().st_mode),
        )
        for item in directory.rglob("*")
    }


def write_copy(target: Path, existing: dict) -> None:
    """依案例建立舊複本；manifest 沒有列 VERSION 時，補上未修改的 VERSION。"""

    def write(path: str, content: str) -> None:
        file = target / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content.encode())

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

    server: support.ReleaseServer
    root: Path
    work: Path

    def download(
        self, *options: str, target: str = "ubuntu", release: str | None = VERSION, **system: str
    ) -> subprocess.CompletedProcess:
        """release 是指定的發佈版本；system 是假系統的 distro 與 version。"""
        args = ["download", target, *options]
        if release is not None:
            args = ["-v", release, *args]
        return support.run_entry(args, server=self.server, directory=self.root, cwd=self.work, **system)

    def execute(self, script: Path) -> subprocess.CompletedProcess:
        """直接執行下載的腳本。"""
        return support.run_entry([], server=self.server, directory=self.root, shell=None, entry=script, cwd=self.work)


@contextmanager
def sandbox(work_name: str = "work") -> Iterator[Sandbox]:
    with tempfile.TemporaryDirectory() as directory, support.ReleaseServer() as server:
        root = Path(directory).resolve()
        work = root / work_name
        work.mkdir()
        server.publish(VERSION, FILES)
        yield Sandbox(server, root, work)


@dataclass
class Outcome:
    process: subprocess.CompletedProcess
    before: dict
    after: dict
    entries: list[str]  # 結束時工作目錄的第一層項目
    temporary: list[str]  # 暫存目錄的殘留


def run_case(case: dict) -> Outcome:
    with sandbox() as box:
        (box.work / "mine.txt").write_text("mine\n", encoding="utf-8")
        if case["existing"] is not None:
            write_copy(box.work / SET_NAME, case["existing"])
        if case.get("download_fails"):
            box.server.remove(VERSION, "ubuntu/chain.sh")
        before = snapshot(box.work)
        process = box.download(*(["--force"] if case["force"] else []))
        return Outcome(
            process,
            before,
            snapshot(box.work),
            sorted(item.name for item in box.work.iterdir()),
            sorted(item.name for item in (box.root / "tmp").iterdir()),
        )


class CaseFileTest(unittest.TestCase):
    def test_case_file_is_well_formed(self) -> None:
        """案例檔的格式正確，且涵蓋全部處理方式。"""
        data = load_cases()
        self.assertEqual(data["schema"], 1)
        names = [case["name"] for case in data["cases"]]
        self.assertEqual(len(names), len(set(names)), "案例名稱重複")

        actions = set()
        for case in data["cases"]:
            with self.subTest(name=case["name"]):
                expect = case["expect"]
                self.assertIn(expect["action"], EXIT_CODES)
                actions.add(expect["action"])
                lists = {key for key, _ in STOP_GROUPS} if expect["action"] == "stop" else set()
                self.assertEqual(set(expect), {"action"} | lists)
                for key in lists:
                    self.assertEqual(expect[key], sorted(expect[key]))
        self.assertEqual(actions, set(EXIT_CODES))


@support.posix_only
class SetRefreshTest(unittest.TestCase):
    def test_cases(self) -> None:
        """執行全部共用案例。"""
        cases = load_cases()["cases"]
        with ThreadPoolExecutor(8) as pool:
            futures = [pool.submit(run_case, case) for case in cases]

        for case, future in zip(cases, futures):
            with self.subTest(name=case["name"]):
                self._check(case, future.result())

    def _check(self, case: dict, outcome: Outcome) -> None:
        process, expect = outcome.process, case["expect"]
        action = expect["action"]
        detail = f"stdout:\n{process.stdout}\nstderr:\n{process.stderr}"

        self.assertEqual(process.returncode, EXIT_CODES[action], detail)
        version_lines = [line for line in process.stdout.splitlines() if "版本：" in line]
        self.assertEqual(version_lines, [f"provision 版本：{VERSION}（指定）"], detail)
        self.assertEqual(outcome.temporary, [], detail)

        had_copy = case["existing"] is not None
        expected_entries = ["mine.txt"] + ([SET_NAME] if had_copy or action == "replace" else [])
        self.assertEqual(outcome.entries, sorted(expected_entries), detail)
        self.assertEqual(outcome.after["mine.txt"], outcome.before["mine.txt"], detail)

        if action == "replace":
            self._check_set(outcome.after, "ubuntu", "指定")
            return
        self.assertEqual(outcome.after, outcome.before, detail)
        if action == "stop":
            listed = [f"  {label}：{path}" for key, label in STOP_GROUPS for path in expect[key]]
            self.assertIn("\n".join(["", STOP_HEADER, *listed, ""]), "\n" + process.stderr, detail)
            prefixes = tuple(f"  {label}：" for _, label in STOP_GROUPS)
            self.assertEqual([line for line in process.stderr.splitlines() if line.startswith(prefixes)], listed, detail)
        else:
            self.assertTrue(any(line.startswith("錯誤：") for line in process.stderr.splitlines()), detail)

    def _check_set(self, work: dict, distro: str, source: str) -> None:
        """work 是工作目錄的 snapshot；整組的內容必須與發佈版完全一致。"""
        prefix = f"provision-{distro}/"
        items = {path.removeprefix(prefix): value for path, value in work.items() if path.startswith(prefix)}
        files = {path: content for path, (content, _) in items.items() if content is not None}
        published = set_files(distro)

        self.assertEqual(set(items) - set(files), {"lib", distro})
        self.assertEqual(set(files), set(published) | {"VERSION", "SHA256SUMS"})
        for path, content in published.items():
            self.assertEqual(files[path], content, path)
            if path.endswith(".sh"):
                self.assertTrue(items[path][1] & stat.S_IXUSR, f"{path} 沒有執行權限")
        self.assertEqual(files["VERSION"].decode(), f"{VERSION}\n{source}\n")

        sums = [line.split("  ", 1) for line in files["SHA256SUMS"].decode().splitlines()]
        self.assertEqual(sorted(path for _, path in sums), sorted([*published, "VERSION"]))
        for digest, path in sums:
            self.assertEqual(digest, hashlib.sha256(files[path]).hexdigest(), path)

    def _assert_ok(self, process: subprocess.CompletedProcess) -> None:
        self.assertEqual(process.returncode, 0, f"stdout:\n{process.stdout}\nstderr:\n{process.stderr}")

    def _assert_direct_run(self, box: Sandbox) -> None:
        box.server.requests.clear()
        process = box.execute(box.work / SET_NAME / "ubuntu" / "chain.sh")
        self._assert_ok(process)
        self.assertEqual(
            process.stdout.splitlines(), [f"provision 版本：{VERSION}（指定）", f"a {VERSION}", f"chain {VERSION}"]
        )
        self.assertEqual(box.server.requests, [])

    def test_downloaded_script_runs_directly(self) -> None:
        """US4-1：下載的腳本可直接執行、不連網，執行後仍視為未修改。"""
        with sandbox() as box:
            self._assert_ok(box.download())
            self._assert_direct_run(box)
            self._assert_ok(box.download())
            self._check_set(snapshot(box.work), "ubuntu", "指定")

    def test_work_path_with_space(self) -> None:
        """工作目錄的路徑含空白時，下載、直接執行與換新都正常。"""
        with sandbox("my work 目錄") as box:
            self._assert_ok(box.download())
            self._assert_direct_run(box)
            self._assert_ok(box.download())
            self._check_set(snapshot(box.work), "ubuntu", "指定")

    def test_automatic_source_is_stored(self) -> None:
        """沒有指定版本時，整組記錄「自動選」。"""
        with sandbox() as box:
            process = box.download(release=None)
            self._assert_ok(process)
            self.assertIn(f"provision 版本：{VERSION}（自動選）", process.stdout.splitlines())
            self._check_set(snapshot(box.work), "ubuntu", "自動選")

    def test_tampered_content_keeps_old_copy(self) -> None:
        """校驗碼不符時以 4 結束，舊複本不變。"""
        with sandbox() as box:
            write_copy(box.work / SET_NAME, {"manifest": {"run.sh": "old\n"}, "files": {"run.sh": "old\n"}})
            box.server.tamper(VERSION, "ubuntu/chain.sh", "echo tampered\n")
            before = snapshot(box.work)
            process = box.download()
            self.assertEqual(process.returncode, 4, process.stderr)
            self.assertEqual(snapshot(box.work), before)

    def test_alpine_set(self) -> None:
        """alpine 的整組只含 alpine 的腳本。"""
        with sandbox() as box:
            self._assert_ok(box.download(target="alpine", distro="alpine", version="3.25.1"))
            self._check_set(snapshot(box.work), "alpine", "指定")


if __name__ == "__main__":
    unittest.main()
