"""以共用案例檢查 Windows 腳本的版本規則，以及 tests/windows_support.py 的測試。

需要 powershell.exe 的測試只在 Windows 執行；案例檔的格式由 tests/test_version_rules.py 檢查。
"""

import contextlib
import hashlib
import http.client
import os
import subprocess
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from unittest import mock
from urllib.parse import urlsplit

from tests import support, windows_support
from tests.test_version_rules import ERROR_EXIT_CODES, SOURCE_TEXT, load_cases
from tools import windows_scripts

SCRIPT = "probe.ps1"
RAW = "/raw/v{}/windows/" + SCRIPT
SUMS = "/releases/download/v{}/SHA256SUMS"
# 同時執行的 powershell.exe 不要太多，避免啟動時間超過時限
WORKERS = 4


def probe(label: str, system_key: str, exit_code: int = 0) -> str:
    """印出自己所屬的版本（label）與共用區段決定的內容，不改動系統。

    版本規則與權限無關，所以不要求系統管理員。
    """
    body = (
        "Invoke-ProvisionMain {\n"
        "    $run = Initialize-ProvisionRun -Name 'probe' -Version $Version -Arguments @($Action) -AllowStandardUser\n"
        f'    Write-ProvisionLine "probe {label} $Action $($run.Version) $($run.Source) $($run.Platform)"\n'
        '    Write-ProvisionLine "directory $($run.Directory)"\n'
        f"    if ({exit_code}) {{ Stop-Provision {exit_code} }}\n"
        "}\n"
    )
    return windows_support.script(body, variables={windows_support.SYSTEM_KEY: system_key})


def lines_with(process: subprocess.CompletedProcess, prefix: str) -> list[str]:
    return [line for line in process.stdout.splitlines() if line.startswith(prefix)]


def describe(process: subprocess.CompletedProcess) -> str:
    return f"結束碼：{process.returncode}\nstdout:\n{process.stdout}\nstderr:\n{process.stderr}"


@dataclass
class Outcome:
    process: subprocess.CompletedProcess
    requests: list[str]
    latest: str | None  # 結束時伺服器的最新版


def run_local(
    text: str, args: list[str], server: windows_support.WindowsReleaseServer, env: dict[str, str] | None = None
) -> Outcome:
    """在只有這支腳本的目錄執行它。"""
    with tempfile.TemporaryDirectory() as directory:
        file = Path(directory) / SCRIPT
        file.write_bytes(text.encode())
        process = windows_support.run_script(file, args, server=server, env=env)
    return Outcome(process, list(server.requests), server.latest)


def run_case(case: dict, via_env: bool, system_key: str) -> Outcome:
    """每次執行都有自己的伺服器與目錄，可以同時進行。"""
    with windows_support.WindowsReleaseServer() as server:
        for version in case["published"]:
            server.publish(version, {SCRIPT: probe(version, system_key)}, latest=False)
        server.latest = case["latest"]

        later = case.get("latest_after_start")
        if later is not None:
            files = {SCRIPT: probe(later, system_key)}

            def publish_later(path: str) -> None:
                # 取 raw 檔案時版本已經決定，此時才發佈新版本；重複發佈的結果相同
                if path.startswith("/raw/"):
                    server.publish(later, files)

            server.on_request = publish_later

        requested = case["requested"]
        args, env = ["apply"], {}
        if requested is not None:
            if via_env:
                env["PROVISION_VERSION"] = requested
            else:
                args += ["-Version", requested]
        # 啟動的檔案與每一版都不同，所以一定要取得該版的檔案
        return run_local(probe("local", system_key), args, server, env)


@windows_support.powershell_only
class VersionRulesTest(unittest.TestCase):
    def test_cases(self) -> None:
        """執行全部共用案例。"""
        # 有指定版本的案例另以 PROVISION_VERSION 再執行一次，期望相同
        runs = [
            (case, via_env)
            for case in load_cases()["cases"]
            for via_env in ((False,) if case["requested"] is None else (False, True))
        ]
        with windows_support.temporary_key(windows_support.SUPPORTED_SYSTEM) as key:
            with ThreadPoolExecutor(WORKERS) as pool:
                futures = [pool.submit(run_case, case, via_env, key) for case, via_env in runs]
        for (case, via_env), future in zip(runs, futures):
            with self.subTest(name=case["name"], via="env" if via_env else "args"):
                self._check(case, future.result())

    def _check(self, case: dict, outcome: Outcome) -> None:
        process, expect = outcome.process, case["expect"]
        detail = describe(process)
        version_lines = [line for line in process.stdout.splitlines() if "版本：" in line]
        raw_requests = [path for path in outcome.requests if path.startswith("/raw/")]

        if "error" in expect:
            self.assertEqual(process.returncode, ERROR_EXIT_CODES[expect["error"]], detail)
            self.assertTrue(any(line.startswith("錯誤：") for line in process.stderr.splitlines()), detail)
            self.assertEqual(version_lines, [], detail)
            self.assertEqual(lines_with(process, "probe"), [], detail)
            self.assertEqual(raw_requests, [], detail)
            if expect["error"] == "invalid-version":
                self.assertEqual(outcome.requests, [], detail)
            return

        version, source = expect["version"], SOURCE_TEXT[expect["source"]]
        self.assertEqual(process.returncode, 0, detail)
        self.assertEqual(version_lines, [f"provision 版本：{version}（{source}）"], detail)
        self.assertEqual(
            lines_with(process, "probe"),
            [f"probe {version} apply {version} {source} {windows_support.PLATFORM}"],
            detail,
        )
        self.assertEqual(raw_requests, [RAW.format(version)], detail)
        # 只決定一次版本；指定版本時不查詢最新版
        self.assertEqual(
            outcome.requests.count("/releases/latest"), 1 if expect["source"] == "automatic" else 0, detail
        )
        if "latest_after_start" in case:
            # 確認新版本確實在執行途中發佈了
            self.assertEqual(outcome.latest, case["latest_after_start"], detail)


@windows_support.powershell_only
class DelegationTest(unittest.TestCase):
    def setUp(self) -> None:
        self.key = self.enterContext(windows_support.temporary_key(windows_support.SUPPORTED_SYSTEM))
        self.server = self.enterContext(windows_support.WindowsReleaseServer())

    def test_same_content_is_not_downloaded_again(self) -> None:
        """自己的內容與該版相同時直接執行；版本行只有一次，結束後刪除暫存目錄。"""
        text = probe("1.0.0", self.key)
        self.server.publish("1.0.0", {SCRIPT: text})
        outcome = run_local(text, ["-Version", "1.0.0"], self.server)
        detail = describe(outcome.process)
        self.assertEqual(outcome.process.returncode, 0, detail)
        self.assertEqual(outcome.requests, [SUMS.format("1.0.0")], detail)
        self.assertEqual(
            [line for line in outcome.process.stdout.splitlines() if not line.startswith("directory ")],
            ["provision 版本：1.0.0（指定）", f"probe 1.0.0 apply 1.0.0 指定 {windows_support.PLATFORM}"],
            detail,
        )
        self._check_directory_removed(outcome.process)

    def test_different_content_runs_that_version(self) -> None:
        """自己的內容與該版不同時改執行該版，動作與結束碼不變；沒有執行自己的內容。"""
        self.server.publish("1.0.0", {SCRIPT: probe("1.0.0", self.key, exit_code=7)})
        self.server.publish("2.0.0", {SCRIPT: probe("2.0.0", self.key)})
        outcome = run_local(probe("2.0.0", self.key), ["restore", "-Version", "1.0.0"], self.server)
        detail = describe(outcome.process)
        self.assertEqual(outcome.process.returncode, 7, detail)
        self.assertEqual(outcome.requests, [SUMS.format("1.0.0"), RAW.format("1.0.0")], detail)
        self.assertEqual(
            [line for line in outcome.process.stdout.splitlines() if not line.startswith("directory ")],
            ["provision 版本：1.0.0（指定）", f"probe 1.0.0 restore 1.0.0 指定 {windows_support.PLATFORM}"],
            detail,
        )
        self._check_directory_removed(outcome.process)

    def test_unusable_release_file(self) -> None:
        """該版的檔案校驗碼不符、無法下載或不在清單內時以 4 停止，不執行任何內容。"""
        text = probe("published", self.key)
        for version in ("1.0.0", "1.1.0"):
            self.server.publish(version, {SCRIPT: text})
        self.server.tamper("1.0.0", SCRIPT, probe("tampered", self.key))
        self.server.remove("1.1.0", SCRIPT)
        self.server.publish("1.2.0", {"other.ps1": text})
        cases = {"1.0.0": "校驗碼不符", "1.1.0": "下載失敗", "1.2.0": "沒有 probe.ps1"}
        for version, reason in cases.items():
            with self.subTest(reason):
                process = run_local(probe("local", self.key), ["-Version", version], self.server).process
                self.assertEqual(process.returncode, 4, describe(process))
                self.assertIn(reason, process.stderr)
                self.assertEqual(lines_with(process, "probe"), [], describe(process))

    def _check_directory_removed(self, process: subprocess.CompletedProcess) -> None:
        (line,) = lines_with(process, "directory ")
        self.assertFalse(Path(line.removeprefix("directory ")).exists(), line)


@windows_support.powershell_only
class PlatformTest(unittest.TestCase):
    def _run_systems(self, systems: list[dict[str, str]]) -> list[Outcome]:
        def run(system: dict[str, str]) -> Outcome:
            with windows_support.temporary_key(system) as key, windows_support.WindowsReleaseServer() as server:
                text = probe("1.0.0", key)
                server.publish("1.0.0", {SCRIPT: text})
                return run_local(text, [], server)

        with ThreadPoolExecutor(WORKERS) as pool:
            return list(pool.map(run, systems))

    def test_supported_systems(self) -> None:
        """支援清單的每個版次都能執行，並辨認出正確的系統。"""
        platforms = windows_scripts.supported_platforms(support.REPO)
        assert platforms
        names, systems = [], []
        for name, platform in platforms.items():
            for edition in platform["edition_ids"]:
                names.append(name)
                systems.append(
                    {
                        "CurrentBuildNumber": str(platform["build"]),
                        "InstallationType": platform["installation_type"],
                        "EditionID": edition,
                    }
                )
        for name, system, outcome in zip(names, systems, self._run_systems(systems)):
            with self.subTest(name, edition=system["EditionID"]):
                detail = describe(outcome.process)
                self.assertEqual(outcome.process.returncode, 0, detail)
                self.assertEqual(
                    lines_with(outcome.process, "probe"), [f"probe 1.0.0 apply 1.0.0 自動選 {name}"], detail
                )

    def test_unsupported_systems(self) -> None:
        """不支援的版本或版次以 3 停止：沒有連線，也沒有執行到腳本自己的內容。"""
        rows = {
            "Server Core": ("26100", "Server Core", "ServerDatacenter"),
            "Server 2019": ("17763", "Server", "ServerStandard"),
            "Server 的其他版次": ("26100", "Server", "ServerTurbine"),
            "Windows 10 家用版": ("19045", "Client", "Core"),
            "Windows 11 23H2": ("22631", "Client", "Professional"),
            "類型與版次不一致": ("26100", "Client", "ServerDatacenter"),
        }
        fields = ("CurrentBuildNumber", "InstallationType", "EditionID")
        systems = {name: dict(zip(fields, row)) for name, row in rows.items()} | {"沒有版本資訊": {}}
        for name, outcome in zip(systems, self._run_systems(list(systems.values()))):
            with self.subTest(name):
                detail = describe(outcome.process)
                self.assertEqual(outcome.process.returncode, 3, detail)
                self.assertIn("錯誤：不支援的系統版本或版次", outcome.process.stderr)
                self.assertEqual(outcome.process.stdout, "", detail)
                self.assertEqual(outcome.requests, [], detail)


def fetch(server: support.ReleaseServer, path: str) -> tuple[int, bytes]:
    address = urlsplit(server.env["PROVISION_RAW_URL"]).netloc
    with contextlib.closing(http.client.HTTPConnection(address, timeout=10)) as connection:
        connection.request("GET", path)
        response = connection.getresponse()
        return response.status, response.read()


class WindowsReleaseServerTest(unittest.TestCase):
    def setUp(self) -> None:
        self.server = self.enterContext(windows_support.WindowsReleaseServer())

    def test_publish(self) -> None:
        """raw、SHA256SUMS 與附件的路徑和內容。"""
        files = {"power.ps1": "\ufeff'電源'\n", "flags.json": "{}\n"}
        self.server.publish("1.0.0", files)
        for name, text in files.items():
            self.assertEqual(fetch(self.server, f"/raw/v1.0.0/windows/{name}"), (200, text.encode()))
        sums = "".join(
            f"{hashlib.sha256(files[name].encode()).hexdigest()}  windows/{name}\n" for name in sorted(files)
        )
        self.assertEqual(fetch(self.server, SUMS.format("1.0.0")), (200, sums.encode()))
        download = "/releases/download/v1.0.0"
        self.assertEqual(fetch(self.server, f"{download}/power.ps1"), (200, files["power.ps1"].encode()))
        # 附件只有腳本
        self.assertEqual(fetch(self.server, f"{download}/flags.json")[0], 404)
        self.assertEqual(self.server.latest, "1.0.0")

    def test_tag_without_release(self) -> None:
        self.server.publish("1.0.0", {SCRIPT: "'x'\n"}, released=False)
        self.assertEqual(fetch(self.server, RAW.format("1.0.0"))[0], 200)
        self.assertEqual(fetch(self.server, SUMS.format("1.0.0"))[0], 404)
        self.assertIsNone(self.server.latest)

    def test_tamper_and_remove(self) -> None:
        """只改變 raw 的回應，SHA256SUMS 不變。"""
        self.server.publish("1.0.0", {SCRIPT: "'x'\n"})
        sums = fetch(self.server, SUMS.format("1.0.0"))
        self.server.tamper("1.0.0", SCRIPT, "'y'\n")
        self.assertEqual(fetch(self.server, RAW.format("1.0.0")), (200, b"'y'\n"))
        self.server.remove("1.0.0", SCRIPT)
        self.assertEqual(fetch(self.server, RAW.format("1.0.0"))[0], 404)
        self.assertEqual(fetch(self.server, SUMS.format("1.0.0")), sums)


class ScriptTextTest(unittest.TestCase):
    def setUp(self) -> None:
        self.common = windows_scripts.common_text(support.REPO)

    def test_script_follows_contract(self) -> None:
        """組出的腳本通過檔頭檢查，共用區段與 common.ps1 相同。"""
        content = windows_support.script("'本文'\n").encode()
        self.assertTrue(content.startswith(b"\xef\xbb\xbf# provision:summary "))
        self.assertEqual(content.count(b"\xef\xbb\xbf"), 1)
        self.assertNotIn(b"\r", content)
        self.assertTrue(content.endswith("\n# provision:common end\n'本文'\n".encode()))
        self.assertEqual(windows_scripts.common_section(content.decode("utf-8-sig")), self.common)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "windows").mkdir()
            (root / "windows" / SCRIPT).write_bytes(content)
            loaded = windows_scripts.load(root)
        self.assertEqual(loaded, {"probe": windows_scripts.Script("probe", "示範", False)})

    def test_embed_common_replaces_old_section(self) -> None:
        text = windows_support.script("'本文'\n")
        old = text.replace(self.common, "# 舊的內容\n")
        self.assertNotEqual(old, text)
        self.assertEqual(windows_support.embed_common(old), text)
        with self.assertRaises(ValueError):
            windows_support.embed_common("'沒有標記'\n")

    def test_replace_variables(self) -> None:
        """只改變指定的三行；反斜線與單引號保持原樣。"""
        values = {
            windows_support.STATE_DIRECTORY: r"C:\Temp\new\1 it's\state",
            windows_support.STATE_KEY: r"HKCU\Software\state",
            windows_support.SYSTEM_KEY: r"HKCU\Software\system",
        }
        section = windows_scripts.common_section(windows_support.script("'本文'\n", variables=values))
        assert section is not None
        before, after = self.common.split("\n"), section.split("\n")
        self.assertEqual(len(before), len(after))
        self.assertEqual(
            [line for old, line in zip(before, after) if old != line],
            [
                r"$ProvisionStateDirectory = 'C:\Temp\new\1 it''s\state'",
                r"$ProvisionStateKey = 'HKCU\Software\state'",
                r"$ProvisionSystemKey = 'HKCU\Software\system'",
            ],
        )

    def test_replace_platforms(self) -> None:
        platforms = {"windows-test": {"build": 1, "installation_type": "Client", "edition_ids": ["Core", "Education"]}}
        text = windows_support.replace_platforms(self.common, platforms)
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / windows_scripts.COMMON
            file.parent.mkdir(parents=True)
            file.write_bytes(text.encode())
            self.assertEqual(windows_scripts.supported_platforms(Path(directory)), platforms)
        # 清單以外的內容不變
        start = self.common.index("$ProvisionPlatforms = @(")
        self.assertEqual(text[:start], self.common[:start])
        rest = self.common[self.common.index("\n)\n", start) :]
        self.assertTrue(text.endswith(rest))

    def test_replacement_requires_one_target(self) -> None:
        """找不到目標或有兩處時失敗，不會悄悄使用真正的位置。"""
        with self.assertRaises(ValueError):
            windows_support.replace_variables(self.common, {"ProvisionMissing": "x"})
        with self.assertRaises(ValueError):
            windows_support.replace_variables(self.common * 2, {windows_support.STATE_KEY: "x"})
        for text in ("# 沒有清單\n", self.common * 2):
            with self.assertRaises(ValueError):
                windows_support.replace_platforms(text, {})


class RunScriptTest(unittest.TestCase):
    def test_missing_powershell_is_a_failure(self) -> None:
        with mock.patch.object(windows_support.shutil, "which", return_value=None):
            with self.assertRaisesRegex(AssertionError, "找不到 powershell.exe"):
                windows_support.powershell()

    def test_command_and_environment(self) -> None:
        """清掉呼叫端的設定，保留空字串參數；沒有伺服器時不會連到 GitHub。"""
        inherited = {"PROVISION_VERSION": "9.9.9", "PROVISION_RUN_DIR": "x", "PSModulePath": "x", "KEPT": "1"}
        with (
            mock.patch.dict(os.environ, inherited),
            mock.patch.object(windows_support, "powershell", return_value="powershell.exe"),
            mock.patch.object(windows_support.subprocess, "run") as run,
        ):
            windows_support.run_script(Path(SCRIPT), ["-Version", ""], server=None, env={"PROVISION_RESULT_FILE": "r"})
        command, options = run.call_args.args[0], run.call_args.kwargs
        self.assertEqual(command[-4:], ["-File", SCRIPT, "-Version", ""])
        self.assertEqual(options["stdin"], subprocess.DEVNULL)
        env = options["env"]
        self.assertEqual(
            {name: value for name, value in env.items() if name.startswith("PROVISION_")},
            {
                "PROVISION_RELEASE_URL": "http://127.0.0.1:9/releases",
                "PROVISION_RAW_URL": "http://127.0.0.1:9/raw",
                "PROVISION_RESULT_FILE": "r",
            },
        )
        self.assertNotIn("PSMODULEPATH", {name.upper() for name in env})
        self.assertEqual(env["KEPT"], "1")


if __name__ == "__main__":
    unittest.main()
