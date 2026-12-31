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
ALL = tuple(load_platforms(ROOT))


def case(**fields):
    return {"name": "basic", "flow": "roundtrip", **fields}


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
        for file, label in ((SETUP_FILE, "前置"), (CHANGE_FILE, "改變")):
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
        for path in ("x.txt", "7zip.ps1", "7zip.basic.verify.ps1", "7zip.setup.ps1", "sub/7zip.json"):
            with self.subTest(path):
                file = f"cases/windows/{path}"
                self.write(file, "{}")
                self.assertEqual(self.reasons(file), ["不認得的檔案"])
                (self.root / file).unlink()


if __name__ == "__main__":
    unittest.main()
