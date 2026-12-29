"""以共用案例檢查入口的版本規則（contracts/shared-cases.md）。"""

import json
import subprocess
import tempfile
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

from tests import support

CASE_FILE = support.REPO / "tests" / "cases" / "version-rules.json"
SOURCE_TEXT = {"specified": "指定", "automatic": "自動選"}
ERROR_EXIT_CODES = {"invalid-version": 2, "version-not-found": 4, "latest-unknown": 4}
SCRIPT = "ubuntu/probe.sh"


def load_cases() -> dict:
    return json.loads(CASE_FILE.read_text(encoding="utf-8"))


def probe_files(version: str) -> dict[str, str]:
    """一個版本的發佈內容；兩支腳本都印出自己所屬的版本。"""
    return support.release_files(
        {
            SCRIPT: support.script(f'echo "probe {version}"\nprovision_run ubuntu/probe-two.sh'),
            "ubuntu/probe-two.sh": support.script(f'echo "probe-two {version}"'),
        }
    )


@dataclass
class Outcome:
    process: subprocess.CompletedProcess
    requests: list[str]
    latest: str | None  # 結束時伺服器的最新版


def run_case(case: dict, shell: str, via_env: bool) -> Outcome:
    """每次執行都有自己的伺服器與暫存目錄，可以同時進行。"""
    with tempfile.TemporaryDirectory() as directory, support.ReleaseServer() as server:
        for version in case["published"]:
            server.publish(version, probe_files(version), latest=False)
        server.latest = case["latest"]

        later = case.get("latest_after_start")
        if later is not None:
            files = probe_files(later)
            lock = threading.Lock()
            published = False

            def publish_later(path: str) -> None:
                # 第一次取 raw 檔案時版本已經決定，此時才發佈新版本
                nonlocal published
                if not path.startswith("/raw/"):
                    return
                with lock:
                    if not published:
                        server.publish(later, files)
                        published = True

            server.on_request = publish_later

        requested = case["requested"]
        args, env = [SCRIPT], {}
        if requested is not None:
            if via_env:
                env["PROVISION_VERSION"] = requested
            else:
                args = ["-v", requested, *args]
        process = support.run_entry(args, server=server, directory=Path(directory), shell=shell, env=env)
        return Outcome(process, list(server.requests), server.latest)


class CaseFileTest(unittest.TestCase):
    def test_case_file_is_well_formed(self) -> None:
        """案例檔的格式正確，且涵蓋全部錯誤種類與兩種來源。"""
        data = load_cases()
        self.assertEqual(data["schema"], 1)
        names = [case["name"] for case in data["cases"]]
        self.assertEqual(len(names), len(set(names)), "案例名稱重複")

        errors, sources = set(), set()
        for case in data["cases"]:
            with self.subTest(name=case["name"]):
                expect = case["expect"]
                if "error" in expect:
                    self.assertEqual(set(expect), {"error"})
                    self.assertIn(expect["error"], ERROR_EXIT_CODES)
                    errors.add(expect["error"])
                else:
                    self.assertEqual(set(expect), {"version", "source"})
                    self.assertIn(expect["source"], SOURCE_TEXT)
                    sources.add(expect["source"])
        self.assertEqual(errors, set(ERROR_EXIT_CODES))
        self.assertEqual(sources, set(SOURCE_TEXT))


@support.posix_only
class VersionRulesTest(unittest.TestCase):
    def test_cases_with_sh(self) -> None:
        """以 sh 執行全部案例。"""
        self._run_cases("sh")

    def test_cases_with_bash(self) -> None:
        """以 bash 執行全部案例。"""
        self._run_cases("bash")

    def _run_cases(self, shell: str) -> None:
        # 有指定版本的案例另以 PROVISION_VERSION 再執行一次，期望相同
        runs = [
            (case, via_env)
            for case in load_cases()["cases"]
            for via_env in ((False,) if case["requested"] is None else (False, True))
        ]
        with ThreadPoolExecutor(8) as pool:
            futures = [pool.submit(run_case, case, shell, via_env) for case, via_env in runs]

        for (case, via_env), future in zip(runs, futures):
            with self.subTest(name=case["name"], shell=shell, via="env" if via_env else "args"):
                self._check(case, future.result())

    def _check(self, case: dict, outcome: Outcome) -> None:
        process, expect = outcome.process, case["expect"]
        output = process.stdout.splitlines()
        version_lines = [line for line in output if "版本：" in line]
        script_lines = [line for line in output if line.startswith("probe")]
        detail = f"stdout:\n{process.stdout}\nstderr:\n{process.stderr}"

        if "error" in expect:
            self.assertEqual(process.returncode, ERROR_EXIT_CODES[expect["error"]], detail)
            self.assertTrue(any(line.startswith("錯誤：") for line in process.stderr.splitlines()), detail)
            self.assertEqual(version_lines, [], detail)
            self.assertEqual(script_lines, [], detail)
            self.assertEqual([path for path in outcome.requests if path.startswith("/raw/")], [], detail)
            if expect["error"] == "invalid-version":
                self.assertEqual(outcome.requests, [], detail)
            return

        version = expect["version"]
        self.assertEqual(process.returncode, 0, detail)
        self.assertEqual(version_lines, [f"provision 版本：{version}（{SOURCE_TEXT[expect['source']]}）"], detail)
        self.assertEqual(script_lines, [f"probe {version}", f"probe-two {version}"], detail)
        if "latest_after_start" in case:
            # 確認新版本確實在執行途中發佈了
            self.assertEqual(outcome.latest, case["latest_after_start"], detail)


if __name__ == "__main__":
    unittest.main()
