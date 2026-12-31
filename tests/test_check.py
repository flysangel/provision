"""tools/check.py 的測試（US2-1、US2-7、US2-8）。"""

import argparse
import contextlib
import io
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tests import support
from tools import check, index, windows_check, windows_scripts

BASE = "linux/ubuntu/demo-base.sh"
BASE_VERIFY = "linux/ubuntu/demo-base.verify.sh"
CHAIN = "linux/ubuntu/demo-chain.sh"
ENTRY = "linux/run.sh"
PLATFORMS = "tools/platforms.json"
LIBRARY = "linux/lib/demo.sh"
CASES = "cases/linux/ubuntu/demo-base.json"
SETUP = "cases/linux/ubuntu/demo-base.setup.sh"
STRICT = "set -euo pipefail\n"
LOAD_COMMON = '. "$(dirname "$0")/../lib/common.sh"\n'
FETCH_LIBRARY = 'sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/demo.sh\n'
LOAD_LIBRARY = '. "$PROVISION_RUN_DIR/lib/demo.sh"\n'
MISSING = [name for name in ("bash", "sh", "shellcheck", "shfmt") if not shutil.which(name)]


class RepoCopy(unittest.TestCase):
    """每個測試使用 repo 的複本，只破壞要測的地方。"""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name) / "repo"
        shutil.copytree(support.REPO / "linux", self.root / "linux")
        shutil.copytree(support.REPO / "windows", self.root / "windows")
        shutil.copytree(support.REPO / "cases" / "windows", self.root / "cases" / "windows")
        for path in (PLATFORMS, windows_scripts.PLATFORMS, index.DOCUMENT):
            (self.root / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(support.REPO / path, self.root / path)

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(text.encode())

    def read(self, path):
        return (self.root / path).read_text(encoding="utf-8")

    def append(self, path, text):
        self.write(path, self.read(path) + text)

    def replace(self, path, old, new):
        text = self.read(path)
        self.assertIn(old, text)
        self.write(path, text.replace(old, new, 1))

    def write_cases(self, *environments, **fields):
        case = {"name": "default", "environments": environments or ("container", "system-container", "vm")}
        self.write(CASES, json.dumps({"schema": 1, "cases": [case | fields]}))

    def call(self, main):
        """執行 main，回傳結束碼與 stdout。"""
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            status = main(argparse.Namespace(), self.root)
        return status, output.getvalue()

    def assert_problems(self, *expected):
        problems = check.run(self.root)
        self.assertEqual({(p.file, p.code) for p in problems}, set(expected), "\n".join(map(str, problems)))
        return problems


@support.posix_only
@unittest.skipUnless(not MISSING, f"缺少命令：{'、'.join(MISSING)}")
class CheckTest(RepoCopy):
    def test_repo_is_clean(self):
        shutil.copytree(support.REPO / "cases", self.root / "cases", dirs_exist_ok=True)
        self.assertEqual(check.run(self.root), [])
        self.assertEqual(self.call(check.main), (0, "離線檢查通過（不含 PowerShell 語法）\n"))

    def test_syntax(self):
        # 語法錯誤的檔案不再回報 lint 與 format
        self.append(BASE, "if true; then\n")
        self.append("linux/lib/common.sh", "fi\n")
        for problem in self.assert_problems((BASE, "syntax"), ("linux/lib/common.sh", "syntax")):
            self.assertNotIn("\n", problem.reason)

    def test_entry_must_be_posix_sh(self):
        self.append(ENTRY, "x=(1 2)\n")
        if subprocess.run(["sh", "-n", self.root / ENTRY], capture_output=True).returncode == 0:
            self.skipTest("這台機器的 sh 接受 Bash 語法")
        (problem,) = self.assert_problems((ENTRY, "syntax"))
        self.assertIn("sh -n", problem.reason)

    def test_lint(self):
        self.append(BASE, "echo $1\necho $2\n")
        first = len(self.read(BASE).splitlines()) - 1
        problems = self.assert_problems((BASE, "lint"))
        self.assertEqual(len(problems), 2)
        for line, problem in enumerate(problems, first):
            self.assertIn(f"第 {line} 行", problem.reason)
            self.assertIn("SC2086", problem.reason)

    def test_format(self):
        self.append(BASE_VERIFY, 'for name in a b; do\n      echo "$name"\ndone\n')
        self.assert_problems((BASE_VERIFY, "format"))

    def test_extension(self):
        script = "#!/usr/bin/env bash\necho\n"
        paths = (
            "linux/ubuntu/tool.bash",
            "linux/ubuntu/tool",
            "linux/ubuntu/nested/tool.sh",
            "linux/tool.sh",
            "linux/debian/tool.sh",
            "linux/lib/index.tsv",
        )
        for path in paths:
            self.write(path, script)
        self.assert_problems(*((path, "extension") for path in paths))

    def test_misplaced_script_is_still_checked(self):
        self.write("linux/debian/tool.sh", "#!/usr/bin/env bash\nfi\n")
        self.assert_problems(("linux/debian/tool.sh", "extension"), ("linux/debian/tool.sh", "syntax"))

    def test_strict_mode(self):
        cases = {
            "腳本的內容不同": (BASE, STRICT, "set -eu\n"),
            "在載入共用函式之後": (BASE, STRICT + LOAD_COMMON, LOAD_COMMON + STRICT),
            "沒有載入共用函式": (BASE, STRICT + LOAD_COMMON, STRICT),
            "檔頭之後有其他行": (BASE, STRICT, "\n" + STRICT),
            "驗證腳本的內容不同": (BASE_VERIFY, STRICT, "set -eu\n"),
            "驗證腳本的位置不同": (BASE_VERIFY, STRICT, "echo\n" + STRICT),
            "驗證腳本的第一行": (BASE_VERIFY, "#!/usr/bin/env bash\n", "#!/bin/bash\n"),
        }
        for name, (path, old, new) in cases.items():
            with self.subTest(name):
                original = self.read(path)
                self.replace(path, old, new)
                self.assert_problems((path, "strict-mode"))
                self.write(path, original)

    def test_verify_script_may_start_with_comments(self):
        self.replace(BASE_VERIFY, STRICT, "# 說明 lib/common.sh\n\n" + STRICT)
        self.assert_problems()

    def test_declaration(self):
        self.replace(BASE, "# provision:environments container system-container vm\n", "")
        self.assert_problems((BASE, "declaration"))

    def test_verify_script_must_not_load_libraries(self):
        original = self.read(BASE_VERIFY)
        for load in (LOAD_COMMON, LOAD_LIBRARY, 'source "$(dirname "$0")/../lib/demo.sh"\n'):
            with self.subTest(load):
                self.write(BASE_VERIFY, original.replace(STRICT, STRICT + load, 1))
                self.assert_problems((BASE_VERIFY, "declaration"))

    def test_verify_script_may_load_system_files(self):
        self.replace(BASE_VERIFY, STRICT, STRICT + ". /usr/lib/os-release\n")
        self.assert_problems()

    def test_library(self):
        self.write(LIBRARY, "#!/usr/bin/env bash\necho demo\n")
        original = self.read(BASE)
        self.append(BASE, FETCH_LIBRARY + LOAD_LIBRARY)
        self.assert_problems()

        self.write(BASE, original + LOAD_LIBRARY)
        self.assert_problems((BASE, "library"))

    def test_library_missing(self):
        self.append(BASE, FETCH_LIBRARY + LOAD_LIBRARY)
        self.assert_problems((BASE, "library"))

    def test_library_must_not_load_libraries(self):
        self.write(LIBRARY, '#!/usr/bin/env bash\n. "$PROVISION_RUN_DIR/lib/common.sh"\n')
        self.assert_problems((LIBRARY, "library"))

    def test_cases(self):
        self.write_cases(setup=True)
        self.write(SETUP, "#!/usr/bin/env bash\n" + STRICT)
        self.assert_problems()

        (self.root / SETUP).unlink()
        self.assert_problems((CASES, "cases"))

    def test_cases_must_match_script(self):
        orphan = "cases/linux/ubuntu/none.json"
        self.write_cases("container")
        self.write(orphan, self.read(CASES))
        self.assert_problems((CASES, "cases"), (orphan, "cases"))

    def test_cases_with_invalid_declaration(self):
        # 不拿無效的宣告比對案例，但仍檢查案例檔本身
        self.replace(BASE, "# provision:environments container system-container vm\n", "")
        self.write_cases()
        self.assert_problems((BASE, "declaration"))

        self.write(CASES, "{")
        self.assert_problems((BASE, "declaration"), (CASES, "cases"))

    def test_cases_without_supported_platforms(self):
        self.write_cases(platforms=["ubuntu-26.04"])
        self.replace(ENTRY, "\nSUPPORTED_PLATFORMS=", "\nexport SUPPORTED_PLATFORMS=")
        self.assert_problems((ENTRY, "platforms"))

        (self.root / ENTRY).unlink()
        self.assert_problems((ENTRY, "platforms"))

    def test_setup_script_is_checked(self):
        self.write_cases(setup=True)
        contents = {
            "syntax": "fi\n",
            "lint": "echo $1\n",
            "format": 'for name in a b; do\n      echo "$name"\ndone\n',
        }
        for code, content in contents.items():
            with self.subTest(code):
                self.write(SETUP, "#!/usr/bin/env bash\n" + STRICT + content)
                self.assert_problems((SETUP, code))

    def test_image_build(self):
        self.replace(CHAIN, "environments container system-container vm", "environments vm")
        self.assert_problems((CHAIN, "image-build"))

    def test_verify_missing(self):
        orphan = "linux/ubuntu/orphan.verify.sh"
        (self.root / BASE_VERIFY).rename(self.root / orphan)
        self.assert_problems((BASE, "verify-missing"), (orphan, "verify-missing"))

    def test_call(self):
        self.replace(CHAIN, "provision_run ubuntu/demo-base.sh", "provision_run ubuntu/none.sh")
        self.assert_problems((CHAIN, "call"))

    def test_platforms_differ(self):
        self.replace(ENTRY, ' ubuntu-26.04"', ' ubuntu-28.04"')
        problems = self.assert_problems((ENTRY, "platforms"))
        self.assertEqual(len(problems), 2)

    def test_platforms_list_missing(self):
        self.replace(ENTRY, "\nSUPPORTED_PLATFORMS=", "\nexport SUPPORTED_PLATFORMS=")
        self.assert_problems((ENTRY, "platforms"))

    def test_platforms_file_unreadable(self):
        for text in ("{", "[]", "{}", '{"platforms": []}'):
            with self.subTest(text):
                self.write(PLATFORMS, text)
                self.assert_problems((PLATFORMS, "platforms"))
        (self.root / PLATFORMS).unlink()
        self.assert_problems((PLATFORMS, "platforms"))

    def test_missing_entry(self):
        (self.root / ENTRY).unlink()
        self.assert_problems((ENTRY, "platforms"))

    def test_index(self):
        self.replace(BASE, "# provision:summary ", "# provision:summary 新的")
        self.assert_problems(("linux/ubuntu/index.tsv", "index"), (index.DOCUMENT, "index"))
        self.assertEqual(self.call(index.main)[0], 0)
        self.assert_problems()

    def test_reports_every_problem(self):
        self.append(BASE, "if true; then\n")
        self.append(BASE_VERIFY, "echo $1\n")
        self.replace(CHAIN, STRICT, "set -eu\n")
        self.write("linux/alpine/notes.txt", "x\n")
        expected = {
            (BASE, "syntax"),
            (BASE_VERIFY, "lint"),
            (CHAIN, "strict-mode"),
            ("linux/alpine/notes.txt", "extension"),
        }
        problems = self.assert_problems(*expected)
        self.assertEqual(problems, sorted(set(problems)))

        status, output = self.call(check.main)
        *lines, summary = output.splitlines()
        self.assertEqual(status, 1)
        self.assertEqual(lines, [f"{p.file}: {p.code}: {p.reason}" for p in problems])
        self.assertEqual(summary, f"離線檢查未通過：{len(problems)} 個問題")


class WindowsTest(RepoCopy):
    """Windows 的規則已接上；各規則的內容由 tests/test_windows_check.py 驗證。"""

    def setUp(self):
        super().setUp()
        # 只測 Windows 的部分，不需要外部檢查工具
        patcher = mock.patch.object(check, "_external", return_value=[])
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_problems_are_reported_once(self):
        self.write("windows/x.exe", "MZ")
        self.write("cases/windows/power.json", "{")
        self.replace("windows/menu.json", '"name": "tls"', '"name": "tls2"')
        problems = self.assert_problems(
            ("windows/x.exe", "binary"),
            ("cases/windows/power.json", "cases"),
            ("windows/menu.json", "windows-items"),
            ("windows/tls2.ps1", "windows-items"),
            ("windows/tls2.verify.ps1", "windows-items"),
            ("cases/windows/tls2.json", "windows-items"),
            ("windows/flags.json", "windows-items"),
        )
        self.assertEqual(problems, sorted(set(problems)))
        self.assertEqual(sum(problem.code == "cases" for problem in problems), 1)

    def test_problems_that_prevent_the_document_are_reported(self):
        # 算不出 docs/scripts.md 時不回報 index，所以原因 MUST 由其他規則回報
        for path, code in (
            ("windows/menu.json", "windows-items"),
            (windows_scripts.PLATFORMS, "windows-platforms"),
            ("windows/power.ps1", "windows-header"),
        ):
            with self.subTest(path):
                original = self.read(path)
                self.write(path, "{")
                self.assertIn((path, code), {(p.file, p.code) for p in check.run(self.root)})
                self.write(path, original)
        self.assert_problems()

    def test_index_includes_windows(self):
        self.replace("windows/power.ps1", "# provision:summary ", "# provision:summary 新的")
        self.assert_problems(("windows/menu.json", "windows-items"), (index.DOCUMENT, "index"))

    def test_missing_directory_never_passes(self):
        shutil.rmtree(self.root / "windows")
        self.assertTrue(windows_check.check(self.root))
        self.assertEqual(self.call(check.main)[0], 1)


class MissingCommandTest(RepoCopy):
    def test_missing_commands_never_pass(self):
        empty = self.root / "empty"
        empty.mkdir()
        with mock.patch.dict(os.environ, {"PATH": str(empty)}):
            problems = check.run(self.root)
        self.assertEqual(
            [(p.file, p.code, p.reason) for p in problems],
            [
                ("linux", "format", "找不到命令：shfmt"),
                ("linux", "lint", "找不到命令：shellcheck"),
                ("linux", "syntax", "找不到命令：bash"),
                ("linux", "syntax", "找不到命令：sh"),
            ],
        )


if __name__ == "__main__":
    unittest.main()
