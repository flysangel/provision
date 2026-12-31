"""tools/index.py 的測試。"""

import argparse
import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

from tools import index, scripts, windows_scripts

FILES = ["linux/alpine/index.tsv", "linux/ubuntu/index.tsv", "docs/scripts.md"]
COLUMNS = "path\tsummary\tenvironments\timage_build\n"


class RepoTestCase(unittest.TestCase):
    """暫存的假 repo 與共用的操作。"""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def script(self, path, summary="示範", environments="container vm", extra=""):
        file = self.root / "linux" / path
        file.parent.mkdir(parents=True, exist_ok=True)
        header = f"#!/usr/bin/env bash\n# provision:summary {summary}\n# provision:environments {environments}\n"
        file.write_bytes((header + extra + "set -euo pipefail\n").encode())

    def run_main(self):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = index.main(argparse.Namespace(), self.root)
        return code, out.getvalue(), err.getvalue()

    def read(self, path):
        return (self.root / path).read_bytes().decode()

    def stale(self):
        return index.stale(self.root, scripts.load(self.root))


class IndexTest(RepoTestCase):
    def test_empty_repo(self):
        self.assertEqual(self.stale(), FILES)
        code, out, err = self.run_main()
        self.assertEqual((code, out, err), (0, "".join(f"已更新：{f}\n" for f in FILES), ""))
        self.assertEqual(self.read("linux/alpine/index.tsv"), COLUMNS)
        self.assertEqual(self.read("linux/ubuntu/index.tsv"), COLUMNS)
        document = self.read("docs/scripts.md")
        self.assertTrue(document.startswith("# 腳本清單\n"))
        self.assertIn("`uv run python -m tools index`", document)
        self.assertEqual(document.count("沒有腳本。"), 2)

    def test_exact_content(self):
        self.script("ubuntu/b.sh", "第二支", "vm")
        self.script("ubuntu/a.sh", "第一支", extra="# provision:image-build yes\n")
        self.assertEqual(self.run_main()[0], 0)
        self.assertEqual(
            self.read("linux/ubuntu/index.tsv"),
            COLUMNS + "ubuntu/a.sh\t第一支\tcontainer,vm\tyes\nubuntu/b.sh\t第二支\tvm\tno\n",
        )
        document = self.read("docs/scripts.md")
        self.assertIn("| 腳本 | 說明 | 支援的實測環境 | 供映像建置使用 |\n", document)
        self.assertIn(
            "| `ubuntu/a.sh` | 第一支 | container, vm | 是 |\n| `ubuntu/b.sh` | 第二支 | vm | 否 |\n", document
        )

    def test_added_script_appears_after_regeneration(self):
        """US5-1：新增腳本後，清單與索引都包含它。"""
        self.script("ubuntu/a.sh")
        self.script("alpine/a.sh")
        self.run_main()
        self.assertEqual(self.stale(), [])
        alpine = (self.root / "linux/alpine/index.tsv").read_bytes()

        self.script("ubuntu/new.sh", "新增的腳本")
        self.assertEqual(self.stale(), ["linux/ubuntu/index.tsv", "docs/scripts.md"])
        code, out, _ = self.run_main()
        self.assertEqual((code, out), (0, "已更新：linux/ubuntu/index.tsv\n已更新：docs/scripts.md\n"))
        self.assertIn("ubuntu/new.sh\t新增的腳本\t", self.read("linux/ubuntu/index.tsv"))
        self.assertIn("| `ubuntu/new.sh` | 新增的腳本 |", self.read("docs/scripts.md"))
        self.assertEqual((self.root / "linux/alpine/index.tsv").read_bytes(), alpine)
        self.assertEqual(self.stale(), [])

    def test_up_to_date(self):
        self.script("ubuntu/a.sh")
        self.run_main()
        self.assertEqual(self.run_main(), (0, "全部都是最新的\n", ""))

    def test_crlf_is_stale(self):
        self.run_main()
        file = self.root / "docs/scripts.md"
        file.write_bytes(file.read_bytes().replace(b"\n", b"\r\n"))
        self.assertEqual(self.stale(), ["docs/scripts.md"])

    def test_pipe_is_escaped_only_in_markdown(self):
        self.script("alpine/a.sh", "甲 | 乙")
        self.run_main()
        self.assertIn("| 甲 \\| 乙 |", self.read("docs/scripts.md"))
        self.assertIn("\t甲 | 乙\t", self.read("linux/alpine/index.tsv"))

    def test_bad_declaration_writes_nothing(self):
        self.script("ubuntu/a.sh", environments="docker")
        code, out, err = self.run_main()
        self.assertEqual((code, out), (1, ""))
        self.assertIn("linux/ubuntu/a.sh: declaration:", err)
        for path in FILES:
            self.assertFalse((self.root / path).exists(), path)


class WindowsIndexTest(RepoTestCase):
    """docs/scripts.md 的 Windows 一節。"""

    PLATFORMS = ("windows-server-2022", "windows-11-24h2")

    def write(self, path, content):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content.encode())

    def windows_script(self, name, summary, reboot="no"):
        param = "param()" if name in windows_scripts.ENTRIES else windows_scripts.ITEM_PARAM
        lines = [f"# provision:summary {summary}", f"# provision:reboot {reboot}", param]
        lines += [*windows_scripts.STRICT, windows_scripts.COMMON_BEGIN, windows_scripts.COMMON_END]
        self.write(windows_scripts.script_path(name), "".join(f"{line}\n" for line in lines))

    def menu(self, *items):
        entries = [{"name": name, "summary": "選單的說明", "platforms": platforms} for name, platforms in items]
        self.write(windows_scripts.MENU, json.dumps(entries))

    def windows_repo(self):
        # 名稱的字母順序與套用順序相反，才能分辨排序依據
        self.windows_script("tls", "甲 | 乙", "yes")
        self.windows_script("ipv6", "停用 IPv6")
        self.windows_script("menu", "選單")
        self.windows_script("provision", "整批")
        self.windows_script("remote-desktop-status", "狀態檢查")
        self.menu(("tls", ["windows-11-24h2"]), ("ipv6", list(self.PLATFORMS)))
        platforms = {name: {} for name in self.PLATFORMS}
        self.write(windows_scripts.PLATFORMS, json.dumps({"schema": 1, "platforms": platforms}))

    def test_section_content(self):
        self.windows_repo()
        self.assertEqual(self.run_main()[0], 0)
        every = "windows-server-2022, windows-11-24h2"
        expected = (
            "\n## windows\n\n| 腳本 | 說明 | 支援的系統 |\n|---|---|---|\n"
            "| `windows/tls.ps1` | 甲 \\| 乙 | windows-11-24h2 |\n"
            f"| `windows/ipv6.ps1` | 停用 IPv6 | {every} |\n"
            f"| `windows/provision.ps1` | 整批 | {every} |\n"
            f"| `windows/menu.ps1` | 選單 | {every} |\n"
            f"| `windows/remote-desktop-status.ps1` | 狀態檢查 | {every} |\n"
        )
        document = self.read("docs/scripts.md")
        self.assertTrue(document.endswith("## ubuntu\n\n沒有腳本。\n" + expected), document)
        self.assertEqual(self.stale(), [])

    def test_changed_summary_is_stale(self):
        self.windows_repo()
        self.run_main()
        self.windows_script("ipv6", "新的說明")
        self.assertEqual(self.stale(), ["docs/scripts.md"])

    def test_no_windows_scripts_has_no_section(self):
        self.write("windows/lib/common.ps1", "")
        self.assertEqual(self.run_main()[0], 0)
        self.assertNotIn("windows", self.read("docs/scripts.md"))
        linux_only = index.render(scripts.load(self.root))["docs/scripts.md"]
        self.assertEqual(self.read("docs/scripts.md"), linux_only)

    def assert_problem(self, expected):
        code, out, err = self.run_main()
        self.assertEqual((code, out), (1, ""))
        self.assertIn(expected, err)
        for path in FILES:
            self.assertFalse((self.root / path).exists(), path)
        # 清單算不出來時只比對索引，不丟例外
        self.assertEqual(self.stale(), FILES[:-1])

    def test_bad_windows_header(self):
        self.windows_repo()
        self.windows_script("ipv6", "停用 IPv6", "maybe")
        self.assert_problem("windows/ipv6.ps1: windows-header:")

    def test_bad_menu(self):
        self.windows_repo()
        for content in ("{", '[{"name": "tls"}]', '[{"name": "tls", "platforms": "windows-11-24h2"}]'):
            with self.subTest(content):
                self.write(windows_scripts.MENU, content)
                self.assert_problem("windows/menu.json: windows-items:")

    def test_menu_does_not_match_scripts(self):
        self.windows_repo()
        self.menu(("tls", ["windows-11-24h2"]))
        self.assert_problem("ipv6")

    def test_missing_platforms(self):
        self.windows_repo()
        (self.root / windows_scripts.PLATFORMS).unlink()
        self.assert_problem("tools/windows-platforms.json: platforms:")


if __name__ == "__main__":
    unittest.main()
