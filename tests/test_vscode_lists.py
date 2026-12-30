"""ubuntu/vscode.sh：擴充功能清單與規格相同，內嵌的預設設定是合法的 JSON。"""

import json
import re
import unittest

from tests.support import REPO

SPEC = REPO / "specs/005-ubuntu-desktop"
FONT = "'LXGW WenKai Mono TC', monospace"


def read(path: str) -> str:
    return (REPO / path).read_text(encoding="utf-8")


def script_extensions(path: str) -> list[str]:
    blocks = re.findall(r"^extensions=\(\n(.*?)^\)$", read(path), re.MULTILINE | re.DOTALL)
    assert len(blocks) == 1, f"{path} 必須只定義一次清單"
    return blocks[0].split()


def embedded(path: str) -> str:
    """寫入 $home/<path> 的 here-document。"""
    pattern = rf'^  provision_user_write "\$user" "\$home/{re.escape(path)}" <<\'EOF\'\n(.*?)^EOF$'
    return re.search(pattern, read("linux/ubuntu/vscode.sh"), re.MULTILINE | re.DOTALL)[1]


class VscodeListsTest(unittest.TestCase):
    def test_extensions_match_the_spec(self) -> None:
        spec = (SPEC / "spec.md").read_text(encoding="utf-8")
        section = re.search(r"^\*\*VS Code 擴充功能.*?\n\n(.*?)\n\n", spec, re.MULTILINE | re.DOTALL)[1]
        expected = [name for row in section.splitlines() for name in re.findall(r"`([^`]+)`", row.split("|")[1])]
        self.assertEqual(len(expected), 6)
        for path in ("linux/ubuntu/vscode.sh", "linux/ubuntu/vscode.verify.sh"):
            with self.subTest(path):
                self.assertEqual(script_extensions(path), expected)

    def test_settings(self) -> None:
        settings = json.loads(embedded(".config/Code/User/settings.json"))
        self.assertIs(settings["redhat.telemetry.enabled"], False)
        self.assertEqual(settings["editor.fontFamily"], FONT)
        self.assertEqual(settings["markdown.preview.fontFamily"], FONT)
        # 舊專案把 *.txt 視為 shell 腳本，不沿用
        self.assertEqual(settings["files.associations"], {"*.sh": "shellscript", "*.vmx": "shellscript"})
        # 指定的格式化工具必須在擴充功能清單內
        extensions = script_extensions("linux/ubuntu/vscode.sh")
        for language in ("[markdown]", "[yaml]"):
            self.assertIn(settings[language]["editor.defaultFormatter"], extensions)

    def test_locale(self) -> None:
        self.assertEqual(json.loads(embedded(".vscode/argv.json")), {"locale": "zh-tw"})


if __name__ == "__main__":
    unittest.main()
