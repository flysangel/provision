"""命令列入口的測試，各命令模組以假模組取代。"""

import contextlib
import io
import subprocess
import sys
import types
import unittest
from pathlib import Path
from unittest import mock

from tools.__main__ import main

根目錄 = Path(__file__).resolve().parent.parent
LINUX_模組 = ("doctor", "check", "selftest", "judge", "index", "release")
模組名稱 = (*LINUX_模組, "windows_scripts", "windows_image", "windows_judge")
全部步驟 = ["check", "selftest", "test container", "test system-container", "test vm", "test windows-vm"]


class CliTest(unittest.TestCase):
    def setUp(self):
        self.呼叫 = []  # (步驟名稱, Namespace)
        self.結束碼 = {}  # 步驟名稱 -> 結束碼
        假模組 = {}
        for 名 in 模組名稱:
            模組 = types.ModuleType(f"tools.{名}")
            模組.main = self._假命令(名)
            假模組[模組.__name__] = 模組
        假模組["tools.release"].affected_main = self._假命令("affected")
        假模組["tools.windows_scripts"].embed_main = self._假命令("embed")
        假模組["tools.windows_scripts"].syntax_main = self._假命令("windows-syntax")
        patcher = mock.patch.dict(sys.modules, 假模組)
        patcher.start()
        self.addCleanup(patcher.stop)

    def _假命令(self, 名):
        def 執行(args):
            步驟 = f"test {args.environment}" if 名 in ("judge", "windows_judge") else 名
            self.呼叫.append((步驟, args))
            return self.結束碼.get(步驟, 0)

        return 執行

    def 執行(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                碼 = main(list(argv))
            except SystemExit as e:
                碼 = e.code
        return 碼, out.getvalue(), err.getvalue()

    def 名稱(self):
        return [步驟 for 步驟, _ in self.呼叫]

    def test_簡單命令分派(self):
        for 名 in ("doctor", "check", "selftest", "index", "affected"):
            with self.subTest(名):
                self.呼叫.clear()
                self.assertEqual(self.執行(名)[0], 0)
                self.assertEqual(self.名稱(), [名])

    def test_test_的參數(self):
        self.assertEqual(self.執行("test", "vm")[0], 0)
        args = self.呼叫[-1][1]
        self.assertEqual((args.environment, args.script, args.timeout), ("vm", [], None))
        self.執行("test", "system-container", "--script", "a/x.sh", "--script", "b/y.sh", "--timeout", "30")
        args = self.呼叫[-1][1]
        self.assertEqual(
            (args.environment, args.script, args.timeout),
            ("system-container", ["a/x.sh", "b/y.sh"], 30),
        )

    def test_Linux_實測不帶_platform(self):
        self.執行("test", "vm")
        self.assertEqual(
            vars(self.呼叫[-1][1]),
            {"command": "test", "environment": "vm", "script": [], "timeout": None},
        )

    def test_windows_vm_的參數(self):
        self.assertEqual(self.執行("test", "windows-vm")[0], 0)
        args = self.呼叫[-1][1]
        self.assertEqual((args.script, args.platform, args.timeout), ([], [], None))
        參數 = ["--script", "windows/openssh.ps1", "--platform", "甲", "--platform", "乙", "--timeout", "60"]
        self.執行("test", "windows-vm", *參數)
        args = self.呼叫[-1][1]
        self.assertEqual(
            (args.script, args.platform, args.timeout),
            (["windows/openssh.ps1"], ["甲", "乙"], 60),
        )
        self.assertEqual(self.名稱(), ["test windows-vm"] * 2)

    def test_platform_只限_windows_vm(self):
        for 環境 in ("container", "system-container", "vm"):
            with self.subTest(環境):
                碼, _, err = self.執行("test", 環境, "--platform", "甲")
                self.assertEqual(碼, 2)
                self.assertIn("--platform", err)
        self.assertEqual(self.呼叫, [])

    def test_windows_腳本命令分派(self):
        for 名 in ("embed", "windows-syntax"):
            with self.subTest(名):
                self.呼叫.clear()
                self.assertEqual(self.執行(名)[0], 0)
                self.assertEqual(self.名稱(), [名])

    def test_windows_image_的參數(self):
        self.執行("windows-image", "measure", "a.iso")
        args = self.呼叫[-1][1]
        self.assertEqual((args.action, args.iso), ("measure", "a.iso"))
        self.執行("windows-image", "build", "甲", "--iso", "b.iso")
        args = self.呼叫[-1][1]
        self.assertEqual((args.action, args.platform, args.iso), ("build", "甲", "b.iso"))
        self.執行("windows-image", "remove", "乙")
        args = self.呼叫[-1][1]
        self.assertEqual((args.action, args.platform), ("remove", "乙"))
        self.assertEqual(self.名稱(), ["windows_image"] * 3)

    def test_release_的參數(self):
        self.執行("release", "1.2.3")
        args = self.呼叫[-1][1]
        self.assertEqual((args.version, args.breaking, args.dry_run), ("1.2.3", [], False))
        self.執行("release", "2.0.0", "--breaking", "甲", "--breaking", "乙", "--dry-run")
        args = self.呼叫[-1][1]
        self.assertEqual((args.version, args.breaking, args.dry_run), ("2.0.0", ["甲", "乙"], True))
        self.assertEqual(self.名稱(), ["release", "release"])

    def test_模組的結束碼原樣回傳(self):
        self.結束碼 = {"doctor": 1, "test vm": 2, "affected": 1}
        self.assertEqual(self.執行("doctor")[0], 1)
        self.assertEqual(self.執行("test", "vm")[0], 2)
        self.assertEqual(self.執行("affected")[0], 1)

    def test_用法錯誤(self):
        for argv in (
            (),
            ("nope",),
            ("test",),
            ("test", "docker"),
            ("test", "vm", "--timeout", "0"),
            ("test", "vm", "--timeout", "-1"),
            ("test", "vm", "--timeout", "1.5"),
            ("verify", "--timeout", "abc"),
            ("release",),
            ("windows-image",),
            ("windows-image", "download"),
            ("windows-image", "measure"),
            ("windows-image", "build", "甲"),
            ("windows-image", "build", "--iso", "a.iso"),
            ("windows-image", "remove"),
            ("test", "windows-vm", "--timeout", "0"),
        ):
            with self.subTest(argv=argv):
                self.assertEqual(self.執行(*argv)[0], 2)
        self.assertEqual(self.呼叫, [])

    def test_verify_依序執行全部步驟(self):
        碼, out, err = self.執行("verify", "--timeout", "45")
        self.assertEqual((碼, err), (0, ""))
        self.assertEqual(self.名稱(), 全部步驟)
        self.assertEqual(out.splitlines(), [f"== {s}" for s in 全部步驟])
        for _, args in self.呼叫[2:]:
            self.assertEqual((args.script, args.timeout), ([], 45))
        self.assertEqual(self.呼叫[-1][1].platform, [])

    def test_verify_未指定時限(self):
        self.執行("verify")
        self.assertEqual([args.timeout for _, args in self.呼叫[2:]], [None] * 4)

    def test_verify_任一步失敗就中止(self):
        for i, 步驟 in enumerate(全部步驟):
            with self.subTest(步驟):
                self.呼叫.clear()
                self.結束碼 = {步驟: 2}
                碼, _, err = self.執行("verify")
                self.assertEqual(碼, 1)
                self.assertEqual(self.名稱(), 全部步驟[: i + 1])
                預期 = [f"失敗：{步驟}"]
                if 全部步驟[i + 1 :]:
                    預期.append("沒有執行：" + "、".join(全部步驟[i + 1 :]))
                self.assertEqual(err.splitlines(), 預期)

    def test_載入入口不載入命令模組(self):
        程式 = (
            "import sys, tools.__main__\n"
            f"print([n for n in {模組名稱!r} if 'tools.' + n in sys.modules])"
        )
        結果 = subprocess.run(
            [sys.executable, "-c", 程式], cwd=根目錄, capture_output=True, text=True, check=True
        )
        self.assertEqual(結果.stdout.strip(), "[]")


if __name__ == "__main__":
    unittest.main()
