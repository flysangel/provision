"""ubuntu/chrome.sh 與它的驗證腳本：受管原則與擴充功能必須與 005 的 spec 相同。"""

import json
import re
import unittest

from tests.support import REPO

SPEC = REPO / "specs/005-ubuntu-desktop/spec.md"
VALUES = {"啟用": True, "停用": False}


def table(text: str, title: str) -> list[list[str]]:
    """「確定的清單」中一個表格的內容，不含標題列。"""
    section = re.search(rf"^\*\*{title}（.*?\n\n(.*?)\n\n", text, re.MULTILINE | re.DOTALL)[1]
    return [[cell.strip() for cell in row.strip("|").split("|")] for row in section.splitlines()[2:]]


def expected() -> dict[str, object]:
    text = SPEC.read_text(encoding="utf-8")
    extensions = [row[1].strip("`") for row in table(text, "Chrome 擴充功能")]
    return {
        name.strip("`"): extensions if name == "`ExtensionInstallForcelist`" else VALUES[value]
        for name, value, _ in table(text, "Chrome 受管原則")
    }


class ChromeListsTest(unittest.TestCase):
    def test_policies_match_spec(self) -> None:
        wanted = expected()
        self.assertEqual(len(wanted), 5)
        self.assertEqual(len(wanted["ExtensionInstallForcelist"]), 1)
        for name in ("chrome.sh", "chrome.verify.sh"):
            with self.subTest(name):
                text = (REPO / "linux/ubuntu" / name).read_text(encoding="utf-8")
                found = re.findall(r"^\{\n.*?^\}(?=\nEOF$)", text, re.MULTILINE | re.DOTALL)
                self.assertEqual(len(found), 1, "清單必須只定義一次")
                self.assertEqual(json.loads(found[0]), wanted)


if __name__ == "__main__":
    unittest.main()
