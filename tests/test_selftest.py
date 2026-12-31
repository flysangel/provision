"""tools/selftest.py 的測試（US2-9、FR-012）。"""

import argparse
import contextlib
import io
import json
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools import check, judge, records, selftest, windows_judge

FIXTURES = support.REPO / selftest.FIXTURES
CASES = json.loads((FIXTURES / "cases.json").read_text(encoding="utf-8"))["cases"]
JUDGE = [case for case in CASES if case["kind"] == "judge"]
WINDOWS = [case for case in CASES if case["kind"] == "windows"]
CHECK = [case for case in CASES if case["kind"] == "check"]
MISSING = [name for name in ("bash", "sh", "curl", "shellcheck", "shfmt") if not shutil.which(name)]
PASSED = records.Record("linux/ubuntu/correct.sh", "container", "ubuntu-24.04", records.PASS, "", "", "", "")


def main(root=support.REPO):
    """執行 main，回傳結束碼與 stdout 的各行。"""
    output = io.StringIO()
    with contextlib.redirect_stdout(output):
        status = selftest.main(argparse.Namespace(), root)
    return status, output.getvalue().splitlines()


@support.posix_only
@unittest.skipUnless(not MISSING, f"缺少命令：{'、'.join(MISSING)}")
class SelftestTest(unittest.TestCase):
    def assert_failed(self, mismatches):
        self.assertEqual(main(), (1, [*mismatches, f"自我檢查未通過：{len(mismatches)} 個案例"]))

    def test_passes_without_real_environments(self):
        with mock.patch("tools.environments.get", side_effect=AssertionError("不能使用真正的環境")) as get:
            self.assertEqual(main(), (0, [f"自我檢查通過：{len(CASES)} 個案例"]))
        get.assert_not_called()

    def test_judge_that_always_passes_is_detected(self):
        with mock.patch.object(judge, "judge", return_value=PASSED):
            self.assert_failed(
                [
                    f"{case['name']}：預期 {records.LABELS[expect['result']]}（{expect['reason']}），實際 通過"
                    for case in JUDGE
                    if (expect := case["expect"])["result"] != records.PASS
                ]
            )

    def test_check_that_finds_nothing_is_detected(self):
        with mock.patch.object(check, "run", return_value=[]):
            self.assert_failed(
                [
                    f"{case['name']}：預期 {'、'.join(case['expect']['codes'])}，實際 沒有問題"
                    for case in CHECK
                    if case["expect"]["codes"]
                ]
            )


@support.posix_only
class CasesTest(unittest.TestCase):
    """案例檔本身，以及不需要外部檢查工具的行為。"""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.fixtures = Path(directory.name) / "selftest"
        shutil.copytree(FIXTURES, self.fixtures)

    def run_cases(self, text):
        (self.fixtures / "cases.json").write_text(text, encoding="utf-8")
        return selftest.run(support.REPO, self.fixtures)

    def test_required_cases(self):
        self.assertLessEqual(
            {
                (records.PASS, ""),
                (records.SKIP, records.NOT_DECLARED),
                (records.FAIL, records.MISSING_TOOL),
                (records.FAIL, records.FIRST_RUN_FAILED),
                (records.FAIL, records.FIRST_VERIFY_FAILED),
                (records.FAIL, records.SECOND_RUN_FAILED),
                (records.FAIL, records.STATE_CHANGED),
                (records.FAIL, records.NO_STATE),
                (records.FAIL, records.TIMEOUT),
            },
            {(case["expect"]["result"], case["expect"]["reason"]) for case in JUDGE},
        )
        self.assertLessEqual(
            {
                (),
                ("syntax",),
                ("format",),
                ("strict-mode",),
                ("declaration",),
                ("image-build",),
                ("verify-missing",),
                ("cases",),
                ("library",),
            },
            {tuple(case["expect"]["codes"]) for case in CHECK},
        )

    def test_required_windows_cases(self):
        self.assertEqual(
            {case["fault"]: (case["expect"]["result"], case["expect"]["reason"]) for case in WINDOWS},
            {
                "": (records.PASS, ""),
                "restore-partial": (records.FAIL, records.RESTORE_STATE_CHANGED),
                "reapply-changes": (records.FAIL, records.STATE_CHANGED),
                "no-skip": (records.FAIL, records.NOT_SKIPPED),
            },
        )

    def test_windows_cases_do_not_need_a_vm(self):
        with mock.patch("importlib.import_module", side_effect=AssertionError("不能載入真正的環境")):
            self.assertEqual(self.run_cases(json.dumps({"schema": 1, "cases": WINDOWS})), [])

    def test_windows_judge_that_always_passes_is_detected(self):
        with mock.patch.object(windows_judge, "run_case", return_value=""):
            mismatches = self.run_cases(json.dumps({"schema": 1, "cases": WINDOWS}))
        self.assertEqual(
            mismatches,
            [
                f"{case['name']}：預期 失敗（{case['expect']['reason']}），實際 通過"
                for case in WINDOWS
                if case["expect"]["result"] == records.FAIL
            ],
        )

    def test_required_multi_case_demos(self):
        self.assertLessEqual(
            {("multi-pass", records.PASS), ("multi-fail", records.FAIL)},
            {(case["script"], case["expect"]["result"]) for case in JUDGE},
        )

    @unittest.skipUnless(shutil.which("bash") and shutil.which("curl"), "缺少命令：bash 或 curl")
    def test_every_case_of_a_demo_is_judged(self):
        cases = [case for case in JUDGE if case["script"].startswith("multi-")]
        # 自我檢查會收走輸出，所以由印出結果的函式取得每個案例的結果
        with mock.patch.object(judge, "_print_result") as printed:
            self.assertEqual(self.run_cases(json.dumps({"schema": 1, "cases": cases})), [])
        self.assertCountEqual(
            [call.args[:3] for call in printed.call_args_list],
            [
                (records.PASS, "ubuntu/multi-pass.sh container ubuntu-24.04 default", ""),
                (records.PASS, "ubuntu/multi-pass.sh container ubuntu-24.04 existing", ""),
                (records.PASS, "ubuntu/multi-pass.sh container ubuntu-24.04 random", ""),
                (records.PASS, "ubuntu/multi-pass.sh container ubuntu-24.04 refused", ""),
                (records.PASS, "ubuntu/multi-pass.sh vm ubuntu-24.04 reboot", ""),
                (records.PASS, "ubuntu/multi-fail.sh container ubuntu-24.04 default", ""),
                (records.FAIL, "ubuntu/multi-fail.sh container ubuntu-24.04 custom", records.FIRST_VERIFY_FAILED),
            ],
        )

    def test_case_files_are_installed_only_for_their_demo(self):
        for name, expected in (("correct", []), ("multi-pass", ["multi-pass.json", "multi-pass.setup.sh"])):
            with self.subTest(name), tempfile.TemporaryDirectory() as directory:
                selftest._install(support.REPO, self.fixtures, name, Path(directory))
                files = (Path(directory) / "cases" / "linux").rglob("*.*")
                self.assertEqual(sorted(file.name for file in files), expected)

    def test_exception_is_reported_for_its_case(self):
        def fake(root, scripts, path, *_):
            if path == "ubuntu/no-state.sh":
                raise RuntimeError("壞掉")
            return PASSED

        cases = [case for case in JUDGE if case["script"] == "no-state" or case["expect"]["result"] == records.PASS]
        self.assertEqual({case["script"] for case in cases}, {"correct", "multi-pass", "no-state"})
        with mock.patch.object(judge, "judge", side_effect=fake):
            self.assertEqual(
                self.run_cases(json.dumps({"schema": 1, "cases": cases})),
                [f"沒有 state 行：預期 失敗（{records.NO_STATE}），實際 RuntimeError: 壞掉"],
            )

    def test_invalid_case_is_reported(self):
        cases = [{**JUDGE[0], "name": "種類錯誤", "kind": "other"}, {**JUDGE[0], "name": "沒有檔案", "script": "none"}]
        mismatches = self.run_cases(json.dumps({"schema": 1, "cases": cases}))
        self.assertEqual([text.split("：")[0] for text in mismatches], ["種類錯誤", "沒有檔案"])

    def test_unusable_case_file_never_passes(self):
        duplicated = json.dumps({"schema": 1, "cases": [JUDGE[0], JUDGE[0]]})
        for text in ("", "{", "[]", "{}", '{"schema": 1, "cases": []}', duplicated):
            with self.subTest(text):
                (mismatch,) = self.run_cases(text)
                self.assertTrue(mismatch.startswith("cases.json："))

    def test_missing_case_file(self):
        status, lines = main(self.fixtures)
        self.assertEqual((status, lines[-1]), (1, "自我檢查未通過：1 個案例"))


if __name__ == "__main__":
    unittest.main()
