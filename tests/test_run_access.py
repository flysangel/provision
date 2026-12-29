"""取用入口的測試：US1-1 到 US1-6、結束碼與直接執行整組內的腳本（contracts/access-cli.md）。"""

import hashlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests import support
from tests.support import release_files, script

OLD, NEW = "1.1.0", "1.2.0"
CHAIN, BASE = "ubuntu/chain.sh", "ubuntu/base.sh"


def versioned(version: str, distro: str = "ubuntu") -> dict[str, str]:
    """三層串接的腳本 top、chain、base，各自印出所屬的版本。"""
    return {
        f"{distro}/top.sh": script(f'echo "ran top {version}"\nprovision_run {distro}/chain.sh'),
        f"{distro}/chain.sh": script(f'echo "ran chain {version}"\nprovision_run {distro}/base.sh'),
        f"{distro}/base.sh": script(f'echo "ran base {version}"'),
    }


def ran(result: subprocess.CompletedProcess) -> list[str]:
    """實際執行的腳本與版本，依執行順序。"""
    return [line.removeprefix("ran ") for line in result.stdout.splitlines() if line.startswith("ran ")]


def version_lines(text: str) -> list[str]:
    return [line for line in text.splitlines() if line.startswith("provision 版本：")]


class AccessCase(unittest.TestCase):
    """每個測試使用自己的暫存目錄、空的 HOME 與模擬伺服器。"""

    def setUp(self) -> None:
        # 目錄名稱含空格，確認路徑都有正確引用
        self.directory = Path(self.enterContext(tempfile.TemporaryDirectory(prefix="provision test "))).resolve()
        self.home = self.directory / "home"
        self.home.mkdir()
        self.server = self.enterContext(support.ReleaseServer())

    def publish(self, version: str = NEW, scripts: dict[str, str] | None = None, **options: bool) -> None:
        self.server.publish(version, release_files(versioned(version) if scripts is None else scripts), **options)

    def run_entry(self, *args: str, env: dict[str, str] | None = None, **options) -> subprocess.CompletedProcess:
        options.setdefault("server", self.server)
        env = {"HOME": str(self.home)} | (env or {})
        return support.run_entry(list(args), directory=self.directory, env=env, **options)

    def assert_success(self, result: subprocess.CompletedProcess, version: str = NEW, source: str = "自動選") -> None:
        """結束碼 0，且版本行只在 stdout 出現一次。"""
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(version_lines(result.stdout), [f"provision 版本：{version}（{source}）"])
        self.assertEqual(version_lines(result.stderr), [])

    def assert_stopped(self, result: subprocess.CompletedProcess, code: int) -> None:
        self.assertEqual(result.returncode, code, result.stderr)
        self.assertRegex(result.stderr, r"(?m)^錯誤：")

    def assert_rejected(self, result: subprocess.CompletedProcess, code: int) -> None:
        """在改動系統、連網與執行腳本之前就停止。"""
        self.assert_stopped(result, code)
        self.assertEqual(result.install_log, "")
        self.assertEqual(self.server.requests, [])
        self.assertEqual(version_lines(result.stdout), [])
        self.assertEqual(ran(result), [])

    def assert_not_requested(self, text: str) -> None:
        self.assertEqual([path for path in self.server.requests if text in path], [])


@support.posix_only
class VersionTest(AccessCase):
    def test_specified_older_version(self) -> None:
        """US1-1：指定較舊的版本時，串接的腳本也來自該版本。"""
        self.publish(OLD)
        self.publish(NEW)
        cases = {
            "-v": (["-v", OLD], {}),
            "-v 帶 v": (["-v", f"v{OLD}"], {}),
            "環境變數": ([], {"PROVISION_VERSION": OLD}),
            "-v 優先": (["-v", OLD], {"PROVISION_VERSION": NEW}),
        }
        for name, (args, env) in cases.items():
            with self.subTest(name):
                result = self.run_entry(*args, CHAIN, env=env)
                self.assert_success(result, OLD, "指定")
                self.assertEqual(ran(result), [f"chain {OLD}", f"base {OLD}"])
        self.assert_not_requested(NEW)

    def test_latest_version(self) -> None:
        """US1-2：不指定版本時使用最新的已發佈版本；空字串視為沒有指定。"""
        self.publish(OLD)
        self.publish(NEW)
        for env in ({}, {"PROVISION_VERSION": ""}):
            with self.subTest(env=env):
                result = self.run_entry(CHAIN, env=env)
                self.assert_success(result)
                self.assertEqual(ran(result), [f"chain {NEW}", f"base {NEW}"])

    def test_unreleased_content_is_not_used(self) -> None:
        """US1-3：只有 tag 的版本與其他 ref 的內容都不會被取用。"""
        self.publish(NEW)
        self.publish("1.3.0", released=False)
        result = self.run_entry(CHAIN)
        self.assert_success(result)
        self.assertEqual(ran(result), [f"chain {NEW}", f"base {NEW}"])
        others = [p for p in self.server.requests if p != "/releases/latest" and f"/v{NEW}" not in p]
        self.assertEqual(others, [])

    def test_entry_and_library_come_from_the_version(self) -> None:
        """入口與共用函式也來自決定的版本，不是手上的 run.sh。"""
        files = release_files(versioned(OLD))
        # 標記寫到 stderr，不影響入口內部讀取 stdout 的步驟
        files["run.sh"] = files["run.sh"].replace("\n", '\necho "released entry" >&2\n', 1)
        files["lib/common.sh"] += '\necho "released library" >&2\n'
        self.server.publish(OLD, files)
        result = self.run_entry("-v", OLD, BASE)
        self.assert_success(result, OLD, "指定")
        self.assertIn("released entry", result.stderr)
        self.assertIn("released library", result.stderr)

    def test_no_credentials(self) -> None:
        """US1-4：HOME 是空目錄、沒有 token 時也能取用。"""
        self.publish()
        result = self.run_entry(BASE, env={"GH_TOKEN": "", "GITHUB_TOKEN": ""})
        self.assert_success(result)
        self.assertEqual(ran(result), [f"base {NEW}"])

    def test_release_published_during_run(self) -> None:
        """US1-5：執行途中發佈新版本，三層串接仍使用一開始決定的版本。"""
        self.publish(OLD)
        newer = release_files(versioned(NEW))

        def publish_newer(path: str) -> None:
            if path.endswith("/ubuntu/top.sh"):
                self.server.publish(NEW, newer)

        self.server.on_request = publish_newer
        result = self.run_entry("ubuntu/top.sh")
        self.assertEqual(self.server.latest, NEW, "沒有在途中發佈新版本")
        self.assert_success(result, OLD)
        self.assertEqual(ran(result), [f"top {OLD}", f"chain {OLD}", f"base {OLD}"])
        self.assert_not_requested(NEW)

    def test_shells(self) -> None:
        """入口能以 sh、bash 與 BusyBox ash 執行。"""
        self.publish()
        entry = support.REPO / "linux" / "run.sh"
        cases = {"sh": ([CHAIN], {"shell": "sh"}), "bash": ([CHAIN], {"shell": "bash"})}
        if busybox := shutil.which("busybox"):
            cases["busybox"] = (["sh", str(entry), CHAIN], {"shell": None, "entry": Path(busybox)})
        for name, (args, options) in cases.items():
            with self.subTest(name):
                result = self.run_entry(*args, **options)
                self.assert_success(result)
                self.assertEqual(ran(result), [f"chain {NEW}", f"base {NEW}"])


@support.posix_only
class RejectionTest(AccessCase):
    def test_unsupported_system(self) -> None:
        """US1-6：不支援的系統在改動系統之前拒絕，即使缺少 curl 也不補裝。"""
        self.publish()
        cases = [
            (BASE, {"version": "20.04"}),
            (BASE, {"machine": "aarch64"}),
            (BASE, {"distro": "debian", "version": "12"}),
            (BASE, {"distro": "alpine", "version": "3.25.1"}),
            ("alpine/base.sh", {"distro": "alpine", "version": "3.24"}),
            ("alpine/base.sh", {"distro": "alpine", "version": "3.250"}),
            ("alpine/base.sh", {}),
        ]
        for path, system in cases:
            with self.subTest(path=path, **system):
                self.assert_rejected(self.run_entry(path, missing=("curl",), **system), 3)

    def test_supported_systems(self) -> None:
        self.publish(scripts=versioned(NEW) | versioned(NEW, "alpine"))
        systems = [("ubuntu", version) for version in ("22.04", "24.04", "26.04")]
        systems += [("alpine", version) for version in ("3.25", "3.25.1")]
        for distro, version in systems:
            with self.subTest(distro=distro, version=version):
                result = self.run_entry(f"{distro}/chain.sh", distro=distro, version=version)
                self.assert_success(result)
                self.assertEqual(ran(result), [f"chain {NEW}", f"base {NEW}"])

    def test_usage_errors(self) -> None:
        """結束碼 2：用法或版本格式錯誤。"""
        self.publish()
        cases = [
            [],
            ["--unknown", BASE],
            ["-v"],
            ["-v", NEW],
            ["-v", "1.2", BASE],
            ["ubuntu/../x.sh"],
            ["x.sh"],
            ["ubuntu/a"],
            ["ubuntu/a.verify.sh"],
            ["debian/a.sh"],
            ["download"],
            ["download", "debian"],
        ]
        for args in cases:
            with self.subTest(args=args):
                self.assert_rejected(self.run_entry(*args), 2)

    def test_help(self) -> None:
        result = self.run_entry("--help")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.install_log, "")
        self.assertEqual(self.server.requests, [])


@support.posix_only
class FetchTest(AccessCase):
    def test_tampered_content_does_not_run(self) -> None:
        """結束碼 4：校驗碼不符的內容不會被執行。"""
        for path in (CHAIN, BASE, "lib/common.sh", "run.sh"):
            with self.subTest(path):
                self.publish()
                marker = self.directory / "tampered"
                content = '#!/bin/sh\n: >"$MARKER"\n'
                self.server.tamper(NEW, path, content)
                if path == "run.sh":
                    # 該版的 run.sh 也是 Release 附件，兩個來源都要替換
                    self.server._files[f"/releases/download/v{NEW}/run.sh"] = content.encode()
                result = self.run_entry(CHAIN, env={"MARKER": str(marker)})
                self.assert_stopped(result, 4)
                self.assertFalse(marker.exists(), "執行了校驗碼不符的內容")
                self.assertNotIn(f"base {NEW}", ran(result))

    def test_missing_content(self) -> None:
        """結束碼 4：下載失敗，或該版沒有這支腳本。"""
        for path in (CHAIN, BASE):
            with self.subTest(removed=path):
                self.publish()
                self.server.remove(NEW, path)
                result = self.run_entry(CHAIN)
                self.assert_stopped(result, 4)
                self.assertNotIn(f"base {NEW}", ran(result))
        with self.subTest("該版沒有這支腳本"):
            self.publish()
            self.assert_stopped(self.run_entry("ubuntu/nope.sh"), 4)

    def test_version_does_not_exist(self) -> None:
        """不存在或只有 tag 的版本：不改用其他版本，也不印出版本行。"""
        self.publish()
        self.publish("1.3.0", released=False)
        for version in ("9.9.9", "1.3.0"):
            with self.subTest(version):
                result = self.run_entry("-v", version, BASE)
                self.assert_stopped(result, 4)
                self.assertEqual(version_lines(result.stdout), [])
                self.assertEqual(ran(result), [])

    def test_latest_is_unknown(self) -> None:
        """無法連網，或還沒有任何已發佈版本。"""
        self.publish(released=False)
        for name, server in {"無法連網": None, "沒有發佈版": self.server}.items():
            with self.subTest(name):
                result = self.run_entry(BASE, server=server)
                self.assert_stopped(result, 4)
                self.assertEqual(version_lines(result.stdout), [])
                self.assertEqual(ran(result), [])


@support.posix_only
class PrerequisiteTest(AccessCase):
    def test_missing_prerequisites_are_installed(self) -> None:
        self.publish(scripts=versioned(NEW) | versioned(NEW, "alpine"))
        for distro, version, manager in (("ubuntu", "24.04", "apt-get"), ("alpine", "3.25", "apk")):
            for missing in (("curl",), ("bash", "curl")):
                with self.subTest(distro=distro, missing=missing):
                    result = self.run_entry(f"{distro}/chain.sh", distro=distro, version=version, missing=missing)
                    self.assert_success(result)
                    self.assertEqual(ran(result), [f"chain {NEW}", f"base {NEW}"])
                    commands = {line.split()[0] for line in result.install_log.splitlines()}
                    self.assertEqual(commands, {manager})

    def test_nothing_is_installed_when_complete(self) -> None:
        """前置都在時不安裝，一般使用者也能執行。"""
        self.publish()
        for uid in (0, 1000):
            with self.subTest(uid=uid):
                result = self.run_entry(BASE, uid=uid)
                self.assert_success(result)
                self.assertEqual(result.install_log, "")

    def test_install_requires_root(self) -> None:
        """結束碼 4：缺少前置但不是 root。"""
        self.publish()
        result = self.run_entry(BASE, missing=("curl",), uid=1000)
        self.assert_stopped(result, 4)
        self.assertEqual(self.server.requests, [])
        self.assertEqual(ran(result), [])


# 把收到的參數與環境變數寫到檔案，不印出來
RECORD = script('printf "<%s>" "$#" "$@" "$EXTRA" >"$OUT"')
SECRET = "secret-value-123"
ARGUMENTS = ["a b", "", "*", "$HOME", "\\n", "line\nbreak", "-v", "9.9.9", "--help", f"--password={SECRET}"]
EXTRA = f"  x * {SECRET}  "


def recorded(args: list[str]) -> str:
    return "".join(f"<{value}>" for value in (str(len(args)), *args, EXTRA))


@support.posix_only
class ScriptTest(AccessCase):
    def test_arguments_and_environment(self) -> None:
        """參數與環境變數原樣傳給腳本，且不會印出來。"""
        chained = script('provision_run ubuntu/record.sh "$@"')
        self.publish(scripts={"ubuntu/record.sh": RECORD, CHAIN: chained})
        for path in ("ubuntu/record.sh", CHAIN):
            for args in (ARGUMENTS, []):
                with self.subTest(path=path, count=len(args)):
                    out = self.directory / "out"
                    out.unlink(missing_ok=True)
                    env = {"OUT": str(out), "EXTRA": EXTRA}
                    result = self.run_entry(path, *args, env=env, cwd=self.directory)
                    self.assert_success(result)
                    self.assertEqual(out.read_text(encoding="utf-8"), recorded(args))
                    self.assertNotIn(SECRET, result.stdout + result.stderr)

    def test_exit_code(self) -> None:
        """腳本的結束碼原樣回傳；被串接的腳本失敗時，呼叫端停止。"""
        self.publish(
            scripts={
                "ubuntu/fail.sh": script("exit 7"),
                CHAIN: script('echo "ran before"\nprovision_run ubuntu/fail.sh\necho "ran after"'),
            }
        )
        self.assertEqual(self.run_entry("ubuntu/fail.sh").returncode, 7)
        result = self.run_entry(CHAIN)
        self.assertEqual(result.returncode, 7, result.stderr)
        self.assertEqual(ran(result), ["before"])

    def test_temporary_files_are_removed(self) -> None:
        self.publish(scripts=versioned(NEW) | {"ubuntu/fail.sh": script("exit 7")})
        cases = {
            "成功": ([CHAIN], 0),
            "腳本失敗": (["ubuntu/fail.sh"], 7),
            "沒有這支腳本": (["ubuntu/nope.sh"], 4),
            "版本不存在": (["-v", "9.9.9", BASE], 4),
        }
        for name, (args, code) in cases.items():
            with self.subTest(name):
                result = self.run_entry(*args)
                self.assertEqual(result.returncode, code, result.stderr)
                self.assertEqual(list((self.directory / "tmp").iterdir()), [])

    def test_message_helpers(self) -> None:
        """provision_ok 與 provision_skip 不結束腳本；provision_die 寫到 stderr 並以 1 結束。"""
        body = 'provision_ok "已完成"\nprovision_skip "已是最新"\necho "ran next"\nprovision_die "壞了"\necho "ran after"'
        self.publish(scripts={BASE: script(body)})
        result = self.run_entry(BASE)
        self.assertEqual(result.returncode, 1, result.stderr)
        lines = result.stdout.splitlines()
        self.assertIn("成功：已完成", lines)
        self.assertIn("略過：已是最新", lines)
        self.assertIn("錯誤：壞了", result.stderr.splitlines())
        self.assertNotIn("壞了", result.stdout)
        self.assertEqual(ran(result), ["next"])

    def test_require_root(self) -> None:
        self.publish(scripts={BASE: script('provision_require_root\necho "ran root"')})
        result = self.run_entry(BASE)
        self.assert_success(result)
        self.assertEqual(ran(result), ["root"])
        result = self.run_entry(BASE, uid=1000)
        self.assert_stopped(result, 1)
        self.assertEqual(ran(result), [])


@support.posix_only
class DownloadedSetTest(AccessCase):
    """直接執行下載的整組；伺服器有更新的版本，但不應被連線。"""

    def setUp(self) -> None:
        super().setUp()
        self.publish("1.3.0")
        self.root = self.directory / "provision-ubuntu"
        self.build()

    def build(self, source: str = "指定") -> None:
        files = release_files(versioned(NEW) | {"ubuntu/record.sh": RECORD})
        sums = "".join(f"{hashlib.sha256(files[p].encode()).hexdigest()}  {p}\n" for p in sorted(files))
        for path, text in (files | {"VERSION": f"{NEW}\n{source}\n", "SHA256SUMS": sums}).items():
            file = self.root / path
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(text, encoding="utf-8")
            if file.suffix == ".sh":
                file.chmod(0o755)

    def run_direct(self, path: str, *args: str, **options) -> subprocess.CompletedProcess:
        return self.run_entry(*args, shell=None, entry=self.root / path, **options)

    def run_set(self, *args: str, **options) -> subprocess.CompletedProcess:
        return self.run_entry(*args, entry=self.root / "run.sh", **options)

    def assert_ran_from_set(self, result: subprocess.CompletedProcess, source: str = "指定") -> None:
        self.assert_success(result, NEW, source)
        self.assertEqual(ran(result), [f"chain {NEW}", f"base {NEW}"])
        self.assertEqual(self.server.requests, [])

    def test_version_and_source(self) -> None:
        """版本與來源取自 VERSION，版本行只印一次。"""
        for source in ("指定", "自動選"):
            self.build(source)
            with self.subTest(source=source, entry="直接執行"):
                self.assert_ran_from_set(self.run_direct(CHAIN), source)
            with self.subTest(source=source, entry="run.sh"):
                self.assert_ran_from_set(self.run_set(CHAIN), source)

    def test_working_directory(self) -> None:
        """不受目前目錄影響，也能以相對路徑執行。"""
        cases = [
            (self.home, self.root / CHAIN),
            (self.directory, Path("provision-ubuntu") / CHAIN),
            (self.root, Path(CHAIN)),
        ]
        for cwd, entry in cases:
            with self.subTest(cwd=cwd.name, entry=str(entry)):
                self.assert_ran_from_set(self.run_entry(shell=None, entry=entry, cwd=cwd))
        with self.subTest("sh run.sh"):
            self.assert_ran_from_set(self.run_entry(CHAIN, entry=Path("run.sh"), cwd=self.root))

    def test_arguments(self) -> None:
        out = self.directory / "out"
        options = {"env": {"OUT": str(out), "EXTRA": EXTRA}, "cwd": self.directory}
        runs = {
            "直接執行": lambda: self.run_direct("ubuntu/record.sh", *ARGUMENTS, **options),
            "run.sh": lambda: self.run_set("ubuntu/record.sh", *ARGUMENTS, **options),
        }
        for name, run in runs.items():
            with self.subTest(name):
                out.unlink(missing_ok=True)
                result = run()
                self.assert_success(result, NEW, "指定")
                self.assertEqual(out.read_text(encoding="utf-8"), recorded(ARGUMENTS))
                self.assertNotIn(SECRET, result.stdout + result.stderr)

    def test_requested_version(self) -> None:
        """指定的版本必須與 VERSION 相同，否則以 2 停止。"""
        self.assert_ran_from_set(self.run_set("-v", NEW, CHAIN))
        other = {"PROVISION_VERSION": "1.3.0"}
        self.assert_rejected(self.run_set("-v", "1.3.0", CHAIN), 2)
        self.assert_rejected(self.run_set(CHAIN, env=other), 2)
        self.assert_rejected(self.run_direct(CHAIN, env=other), 2)

    def test_missing_script(self) -> None:
        """整組內沒有的腳本以 4 停止，不會改由網路取得。"""
        self.assert_stopped(self.run_set("ubuntu/nope.sh"), 4)
        (self.root / BASE).unlink()
        result = self.run_direct(CHAIN)
        self.assert_stopped(result, 4)
        self.assertEqual(ran(result), [f"chain {NEW}"])
        self.assertEqual(self.server.requests, [])

    def test_unsupported_system(self) -> None:
        """直接執行時也先檢查平台。"""
        self.assert_rejected(self.run_direct(CHAIN, version="20.04", missing=("curl",)), 3)


if __name__ == "__main__":
    unittest.main()
