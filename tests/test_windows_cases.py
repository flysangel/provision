"""tools/windows_cases.py 的測試。"""

import json
import tempfile
import unittest
from pathlib import Path

from tools import windows_cases
from tools.scripts import ROOT, ScriptError
from tools.windows_scripts import PLATFORMS, load_platforms

FILE = "cases/windows/7zip.json"
SETUP_FILE = "cases/windows/7zip.basic.setup.ps1"
CHANGE_FILE = "cases/windows/7zip.basic.change.ps1"
RUN_FILE = "cases/windows/7zip.basic.check.ps1"
ALL = tuple(load_platforms(ROOT))


def case(**fields):
    return {"name": "basic", "flow": "roundtrip", **fields}


def steps(*items, **fields):
    return {"name": "basic", "flow": "steps", "steps": list(items), **fields}


class WindowsCasesTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.write(PLATFORMS, (ROOT / PLATFORMS).read_bytes())
        self.write("windows/7zip.ps1", "# 假的內容\n")
        self.write("windows/7zip.verify.ps1", "# 假的內容\n")

    def write(self, path, content):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content if isinstance(content, bytes) else content.encode())

    def cases(self, *items, file=FILE, **document):
        self.write(file, json.dumps({"schema": 1, "cases": list(items), **document}))

    def load(self):
        return windows_cases.load(self.root, "7zip")

    def reasons(self, file=FILE):
        found = windows_cases.check(self.root)
        self.assertEqual({(p.file, p.code) for p in found} - {(file, "cases")}, set())
        return [p.reason for p in found]

    def assert_invalid(self, expected):
        """load 與 check 都回報同一個問題。"""
        with self.assertRaises(windows_cases.CaseError) as caught:
            self.load()
        self.assertIsInstance(caught.exception, ScriptError)
        self.assertIn(expected, "\n".join(p.reason for p in caught.exception.problems))
        self.assertIn(expected, "\n".join(self.reasons()))

    def test_paths(self):
        self.assertEqual(windows_cases.case_file("7zip"), FILE)
        self.assertEqual(windows_cases.setup_path("7zip", "basic"), SETUP_FILE)
        self.assertEqual(windows_cases.change_path("7zip", "basic"), CHANGE_FILE)

    def test_nothing_to_check(self):
        with tempfile.TemporaryDirectory() as directory:
            self.assertEqual(windows_cases.check(Path(directory)), [])

    def test_missing_case_file(self):
        self.assertEqual(self.load(), ())
        self.assertEqual(self.reasons(), ["缺少 windows/7zip.ps1 的案例檔"])

    def test_defaults(self):
        self.cases(case())
        self.assertEqual(self.load(), (windows_cases.Case("basic", "roundtrip"),))
        self.assertEqual(self.reasons(), [])

    def test_all_fields(self):
        self.write(SETUP_FILE, "")
        self.write(CHANGE_FILE, "")
        self.write("cases/windows/7zip.flow.setup.ps1", "")
        self.cases(
            case(setup=True, change=True, lose_record=True, via="ssh"),
            case(name="flow", flow="script", setup=True, platforms=[ALL[0]], via="desktop"),
        )
        self.assertEqual(self.reasons(), [])
        self.assertEqual(
            self.load(),
            (
                windows_cases.Case("basic", "roundtrip", True, True, True, None, "ssh"),
                windows_cases.Case("flow", "script", setup=True, platforms=(ALL[0],), via="desktop"),
            ),
        )

    def test_applies(self):
        self.assertTrue(windows_cases.Case("a", "roundtrip").applies(ALL[0]))
        limited = windows_cases.Case("a", "roundtrip", platforms=(ALL[0],))
        self.assertTrue(limited.applies(ALL[0]))
        self.assertFalse(limited.applies(ALL[1]))

    def test_invalid_documents(self):
        for content, expected in {
            b"\xff": "不是 UTF-8",
            b"{": "不是有效的 JSON",
            b"\xef\xbb\xbf{}": "不是有效的 JSON",
            b"[" * 200000: "不是有效的 JSON",
            b'{"schema": 1,\r\n"cases": [{"name": "a", "flow": "roundtrip"}]}': "換行必須是 LF",
            b'{"schema": 1, "schema": 1, "cases": []}': "重複的欄位",
            b"[]": "必須是物件",
            b'{"schema": 1}': "缺少欄位：cases",
            b'{"schema": 1, "cases": []}': "至少一個案例",
            b'{"schema": 1, "cases": {}}': "至少一個案例",
            b'{"schema": 1, "cases": [1]}': "cases[0]：必須是物件",
        }.items():
            with self.subTest(content[:40]):
                self.write(FILE, content)
                self.assert_invalid(expected)

    def test_invalid_schema(self):
        for value in (True, 1.0, "1", 2, None):
            with self.subTest(value):
                self.cases(case(), schema=value)
                self.assert_invalid("schema 必須是 1")
        self.cases(case(), other=1)
        self.assert_invalid("不認得的欄位")

    def test_invalid_fields(self):
        for fields, expected in (
            ({"name": "Bad"}, "name 必須符合"),
            ({"name": "a\n"}, "name 必須符合"),
            ({"name": 1}, "name 必須符合"),
            ({"flow": "other"}, "flow 必須是"),
            ({"flow": []}, "flow 必須是"),
            ({"setup": 1}, "setup 必須是 true 或 false"),
            ({"change": "true"}, "change 必須是 true 或 false"),
            ({"lose_record": None}, "lose_record 必須是 true 或 false"),
            ({"setup": True}, "缺少前置腳本"),
            ({"change": True}, "缺少改變腳本"),
            ({"flow": "script"}, "script 的 setup 必須是 true"),
            ({"flow": "script", "setup": False}, "script 的 setup 必須是 true"),
            ({"flow": "script", "change": False}, "change 只用於 roundtrip"),
            ({"flow": "script", "lose_record": True}, "lose_record 只用於 roundtrip"),
            ({"platforms": []}, "platforms 必須是"),
            ({"platforms": None}, "platforms 必須是"),
            ({"platforms": [1]}, "platforms 必須是"),
            ({"platforms": [ALL[0], ALL[0]]}, "platforms 有重複"),
            ({"platforms": ["windows-7"]}, "不認得的系統"),
            ({"via": "rdp"}, "via 必須是"),
            ({"via": None}, "via 必須是"),
            ({"unknown": 1}, "不認得的欄位"),
        ):
            with self.subTest(fields):
                self.cases(case(**fields))
                self.assert_invalid(expected)

    def test_steps(self):
        self.write(RUN_FILE, "")
        default = {"user": "bigred", "password": "default"}
        self.cases(
            steps(
                {"run": "check"},
                {"connect": ["bigred", "alice", default]},
                {"disconnect": True},
                {"reboot": True},
                {"connect": ["bigred", "alice"], "expect": "not-together"},
                {"connect": ["alice", "Alice"], "expect": "one-session"},
                {"ssh": "bigred", "expect": "reminder"},
                {"run": "check"},
                platforms=[ALL[0]],
                environment={"PROVISION_TERMWRAP_ACCEPT_RISK": "yes"},
            ),
            case(name="other"),
        )
        self.assertEqual(self.reasons(), [])
        login, step = windows_cases.Login, windows_cases.Step
        bigred, alice = login("bigred"), login("alice")
        found = self.load()[0]
        self.assertEqual(
            found.steps,
            (
                step("run", "check"),
                step("connect", logins=(bigred, alice, login("bigred", True)), expect="together"),
                step("disconnect"),
                step("reboot"),
                step("connect", logins=(bigred, alice), expect="not-together"),
                step("connect", logins=(alice, login("Alice")), expect="one-session"),
                step("ssh", logins=(bigred,), expect="reminder"),
                step("run", "check"),
            ),
        )
        self.assertEqual(found.environment, {"PROVISION_TERMWRAP_ACCEPT_RISK": "yes"})
        self.assertEqual(windows_cases.run_path("7zip", "basic", "check"), RUN_FILE)

    def test_invalid_steps(self):
        for item, expected in (
            (1, "第 1 步：必須是物件"),
            ({}, "必須恰有一個動作"),
            ({"expect": "together"}, "必須恰有一個動作"),
            ({"run": "a", "reboot": True}, "必須恰有一個動作"),
            ({"wait": 1}, "必須恰有一個動作"),
            ({"reboot": True, "wait": 1}, "不認得的欄位"),
            ({"reboot": True, "expect": "together"}, "不認得的欄位"),
            ({"reboot": False}, "reboot 必須是 true"),
            ({"disconnect": 1}, "disconnect 必須是 true"),
            ({"run": "missing"}, "缺少步驟的腳本 cases/windows/7zip.basic.missing.ps1"),
            ({"run": "setup"}, "run 必須符合"),
            ({"run": "change"}, "run 必須符合"),
            ({"run": "Bad"}, "run 必須符合"),
            ({"run": ["a"]}, "run 必須符合"),
            ({"connect": "bigred"}, "connect 必須是 1 到 3 個"),
            ({"connect": []}, "connect 必須是 1 到 3 個"),
            ({"connect": ["a", "b", "c", "d"]}, "connect 必須是 1 到 3 個"),
            ({"connect": ["a b"]}, "帳號的名稱不正確"),
            ({"connect": [1]}, "帳號的名稱不正確"),
            ({"connect": ["a"], "expect": "reminder"}, "expect 必須是 together"),
            ({"connect": ["a"], "expect": []}, "expect 必須是 together"),
            ({"connect": ["a"], "expect": "not-together"}, "至少兩個不同的帳號"),
            ({"connect": ["a", "A"], "expect": "not-together"}, "至少兩個不同的帳號"),
            ({"connect": ["a", "b"], "expect": "one-session"}, "同一個帳號列兩次"),
            ({"connect": ["a"], "expect": "one-session"}, "同一個帳號列兩次"),
            ({"connect": [{"user": "a"}]}, "缺少欄位：password"),
            ({"connect": [{"user": "a", "password": "default", "x": 1}]}, "不認得的欄位"),
            ({"ssh": "a"}, "expect 必須是 reminder"),
            ({"ssh": ["a"], "expect": "reminder"}, "ssh 必須是一個帳號"),
            ({"ssh": "a b", "expect": "reminder"}, "ssh 必須是一個帳號"),
        ):
            with self.subTest(item):
                self.cases(steps(item))
                self.assert_invalid(expected)

    def test_steps_case_fields(self):
        for item, expected in (
            ({"name": "basic", "flow": "steps"}, "至少一步"),
            (steps(), "至少一步"),
            (steps() | {"steps": {}}, "至少一步"),
            (case(steps=[{"reboot": True}]), "steps 只用於 steps 流程"),
            (steps({"reboot": True}, setup=False), "steps 流程不可使用 setup"),
            (steps({"reboot": True}, change=True), "steps 流程不可使用 change"),
            (steps({"reboot": True}, lose_record=True), "steps 流程不可使用 lose_record"),
            (steps({"reboot": True}, via="serial"), "steps 流程不可使用 via"),
        ):
            with self.subTest(item):
                self.cases(item)
                self.assert_invalid(expected)

    def test_password_is_rejected_without_printing_it(self):
        self.cases(steps({"connect": [{"user": "a", "password": "S3cret-value"}]}))
        self.assert_invalid("password 只能是 default")
        self.assertNotIn("S3cret", "\n".join(self.reasons()))

    def test_environment(self):
        for flow in (case(), steps({"reboot": True}), case(flow="script", setup=True)):
            self.write(SETUP_FILE, "")
            self.cases(flow | {"environment": {"PROVISION_ACCOUNTS": "[]"}})
            with self.subTest(flow["flow"]):
                self.assertEqual(self.load()[0].environment, {"PROVISION_ACCOUNTS": "[]"})
        for value, expected in (
            ([], "environment 必須是"),
            ({"PROVISION_A": 1}, "environment 必須是"),
            ({"PATH": "x"}, "PROVISION_ 開頭"),
            ({"PROVISION_a": "x"}, "PROVISION_ 開頭"),
            ({"PROVISION_BIGRED_PASSWORD": "x"}, "不可設定 PROVISION_BIGRED_PASSWORD"),
            ({"PROVISION_TEST_X": "x"}, "不可設定 PROVISION_TEST_X"),
        ):
            with self.subTest(value):
                self.cases(case(environment=value))
                self.assert_invalid(expected)

    def test_required_fields(self):
        for key in ("name", "flow"):
            with self.subTest(key):
                item = case()
                del item[key]
                self.cases(item)
                self.assert_invalid(f"缺少欄位：{key}")

    def test_duplicate_names(self):
        self.cases(case(), case())
        self.assert_invalid("案例的 name 重複：basic")

    def test_coverage(self):
        self.write(SETUP_FILE, "")
        self.cases(case(flow="script", setup=True), case(name="one", platforms=list(ALL[1:])))
        self.assertEqual(self.reasons(), [f"{ALL[0]} 沒有 roundtrip 案例"])
        self.assertEqual(len(self.load()), 2)

    def test_coverage_of_limited_items(self):
        """不適用的系統要有 script，roundtrip 不能代替它。"""
        file = "cases/windows/termwrap.json"
        self.cases(case())
        self.write("windows/termwrap.ps1", "")
        self.write("cases/windows/termwrap.refuse.setup.ps1", "")
        clients = [p for p in ALL if "server" not in p]
        servers = [p for p in ALL if "server" in p]
        refuse = case(name="refuse", flow="script", setup=True, platforms=servers)
        self.cases(case(), file=file)
        (self.root / "cases/windows/termwrap.refuse.setup.ps1").unlink()
        self.assertEqual(self.reasons(file), [f"{p} 沒有 script 案例" for p in servers])
        self.write("cases/windows/termwrap.refuse.setup.ps1", "")
        self.cases(refuse, file=file)
        self.assertEqual(self.reasons(file), [f"{p} 沒有 roundtrip 案例" for p in clients])
        self.cases(case(platforms=clients), refuse, file=file)
        self.assertEqual(self.reasons(file), [])

    def test_entries_need_no_roundtrip(self):
        self.cases(case())
        for name in ("provision", "menu"):
            self.write(f"windows/{name}.ps1", "")
            self.write(f"cases/windows/{name}.basic.setup.ps1", "")
            self.cases(case(flow="script", setup=True), file=f"cases/windows/{name}.json")
        self.assertEqual(windows_cases.check(self.root), [])

    def test_case_file_without_script(self):
        self.cases(case())
        file = "cases/windows/tls.json"
        self.cases(case(), file=file)
        self.assertEqual(self.reasons(file), ["沒有對應的腳本 windows/tls.ps1"])

    def test_unused_scripts(self):
        for file, label in ((SETUP_FILE, "前置"), (CHANGE_FILE, "改變"), (RUN_FILE, "步驟的")):
            with self.subTest(file):
                self.write(file, "")
                self.cases(case())
                self.assertEqual(self.reasons(file), [f"沒有案例使用這個{label}腳本"])
                (self.root / file).unlink()

    def test_script_without_case_file(self):
        self.cases(case())
        file = "cases/windows/tls.basic.setup.ps1"
        self.write(file, "")
        self.assertEqual(self.reasons(file), ["沒有對應的案例檔"])

    def test_unexpected_files(self):
        self.cases(case())
        for path in ("x.txt", "7zip.ps1", "7zip.basic.Bad.ps1", "7zip.setup.ps1", "sub/7zip.json"):
            with self.subTest(path):
                file = f"cases/windows/{path}"
                self.write(file, "{}")
                self.assertEqual(self.reasons(file), ["不認得的檔案"])
                (self.root / file).unlink()


if __name__ == "__main__":
    unittest.main()
