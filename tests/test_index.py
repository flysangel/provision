"""tools/index.py 的測試。"""

import argparse
import contextlib
import io
import tempfile
import unittest
from pathlib import Path

from tools import index, scripts

FILES = ["linux/alpine/index.tsv", "linux/ubuntu/index.tsv", "docs/scripts.md"]
COLUMNS = "path\tsummary\tenvironments\timage_build\n"


class IndexTest(unittest.TestCase):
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


if __name__ == "__main__":
    unittest.main()
