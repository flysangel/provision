"""tools/windows_scripts.py 的測試。"""

import argparse
import codecs
import contextlib
import hashlib
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from tools import windows_scripts
from tools.scripts import Problem, ScriptError

BOM = codecs.BOM_UTF8
STRICT = "$ErrorActionPreference = 'Stop'\nSet-StrictMode -Version Latest\n"
MARKERS = "# provision:common begin\n# provision:common end\n"
ITEM_PARAM = (
    "param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', "
    "[string]$Version = '')\n"
)
ENTRY_PARAM = "param(\n    # 動作 :)\n    [string]$Action = ')',\n    [string[]]$Only = @()\n)\n"
VERIFY = "# 讀回狀態\nparam([ValidateSet('applied')][string]$Expect)\n" + STRICT + "'state: a=b'\n"
PLATFORMS = """$ProvisionPlatforms = @(
    @{ Id = 'windows-server-2022'; Build = 20348; Type = 'Server'; Editions = @('ServerStandard', 'ServerStandardEval') }
    @{ Id = 'windows-11-24h2'; Build = 26100; Type = 'Client'; Editions = @('Enterprise') }
)
"""


class WindowsScriptsTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def write(self, path, text, bom=True):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes((BOM if bom else b"") + text.encode())

    def script(self, name, summary="示範", reboot="no", param=None, body="'本文'\n"):
        param = param or (ENTRY_PARAM if name in windows_scripts.ENTRIES else ITEM_PARAM)
        header = f"# provision:summary {summary}\n# provision:reboot {reboot}\n"
        self.write(f"windows/{name}.ps1", header + param + STRICT + MARKERS + body)
        self.write(f"windows/{name}.verify.ps1", VERIFY)

    def files(self):
        return [(p.file, p.code) for p in windows_scripts.scan(self.root)[1]]

    def run_main(self, main):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = main(argparse.Namespace(), self.root)
        return code, out.getvalue(), err.getvalue()


class ScanTest(WindowsScriptsTest):
    def test_without_windows_directory(self):
        self.assertEqual(windows_scripts.script_names(self.root), [])
        self.assertEqual(windows_scripts.scan(self.root), ({}, []))
        self.assertEqual(windows_scripts.published_files(self.root), [])

    def test_reads_header(self):
        self.script("tls", "停用舊的 TLS", "yes")
        self.script("provision")
        self.script("menu", param="param([string]$Version = '')\n")
        self.write(windows_scripts.COMMON, "# common\n")
        loaded = windows_scripts.load(self.root)
        self.assertEqual(list(loaded), ["menu", "provision", "tls"])
        self.assertEqual(loaded["tls"], windows_scripts.Script("tls", "停用舊的 TLS", True))
        self.assertEqual(loaded["tls"].path, "windows/tls.ps1")
        self.assertEqual(loaded["tls"].verify_path, "windows/tls.verify.ps1")
        self.assertFalse(loaded["provision"].reboot)

    def test_bad_headers(self):
        header = "# provision:summary 示範\n# provision:reboot no\n"
        cases = {
            "空的檔案": "",
            "沒有 summary": "# provision:reboot no\n" + ITEM_PARAM + STRICT + MARKERS,
            "空的 summary": "# provision:summary \n# provision:reboot no\n" + ITEM_PARAM + STRICT + MARKERS,
            "summary 含 tab": "# provision:summary a\tb\n# provision:reboot no\n" + ITEM_PARAM + STRICT + MARKERS,
            "沒有 reboot": "# provision:summary 示範\n" + ITEM_PARAM + STRICT + MARKERS,
            "reboot 的值": "# provision:summary 示範\n# provision:reboot maybe\n" + ITEM_PARAM + STRICT + MARKERS,
            "檔頭順序相反": "# provision:reboot no\n# provision:summary 示範\n" + ITEM_PARAM + STRICT + MARKERS,
            "多出的欄位": header + "# provision:other x\n" + ITEM_PARAM + STRICT + MARKERS,
            "檔頭前有空行": "\n" + header + ITEM_PARAM + STRICT + MARKERS,
            "沒有 param": header + STRICT + MARKERS,
            "param 不同": header + "param([string]$Version = '')\n" + STRICT + MARKERS,
            "沒有嚴格模式": header + ITEM_PARAM + MARKERS,
            "嚴格模式順序相反": header + ITEM_PARAM + "\n".join(STRICT.splitlines()[::-1]) + "\n" + MARKERS,
            "沒有標記": header + ITEM_PARAM + STRICT,
            "只有 begin": header + ITEM_PARAM + STRICT + MARKERS.splitlines()[0] + "\n",
            "標記重複": header + ITEM_PARAM + STRICT + MARKERS + MARKERS,
            "標記之前有其他內容": header + ITEM_PARAM + STRICT + "'x'\n" + MARKERS,
        }
        for name, text in cases.items():
            with self.subTest(name):
                self.write("windows/tls.ps1", text)
                self.assertEqual(set(self.files()), {("windows/tls.ps1", "windows-header")})
                with self.assertRaises(ScriptError):
                    windows_scripts.load(self.root)

    def test_bad_name(self):
        self.script("Bad_name")
        self.assertEqual(self.files(), [("windows/Bad_name.ps1", "windows-header")])

    def test_entry_header(self):
        cases = {
            "reboot 是 yes": {"reboot": "yes"},
            "param 沒有結束": {"param": "param(\n    [string]$Version\n"},
            "param 之後同一行有內容": {"param": "param([string]$Version); 'x'\n"},
        }
        for name, kwargs in cases.items():
            for entry in windows_scripts.ENTRIES:
                with self.subTest(name, entry=entry):
                    self.script(entry, **kwargs)
                    self.assertEqual(self.files(), [(f"windows/{entry}.ps1", "windows-header")])
                    self.script(entry)
                    self.assertEqual(self.files(), [])

    def test_verify_scripts(self):
        self.script("tls")
        cases = {
            "沒有 param": STRICT,
            "沒有嚴格模式": "param([string]$Expect)\n'x'\n",
            "param 之前有指令": "'x'\n" + VERIFY,
            "有共用區段": VERIFY + MARKERS,
            "有遠端桌面區段": VERIFY + MARKERS.replace("common", "remote-desktop"),
        }
        for name, text in cases.items():
            with self.subTest(name):
                self.write("windows/tls.verify.ps1", text)
                self.assertEqual(self.files(), [("windows/tls.verify.ps1", "windows-header")])


class EmbedTest(WindowsScriptsTest):
    def test_common_section(self):
        self.assertEqual(windows_scripts.common_section(MARKERS), "")
        self.assertEqual(windows_scripts.common_section(MARKERS.replace("\n", "\na\n\n", 1)), "a\n\n")
        begin, end = MARKERS.splitlines()
        for text in ("", begin, end, f"{end}\n{begin}\n", MARKERS + begin, MARKERS + end):
            with self.subTest(text):
                self.assertIsNone(windows_scripts.common_section(text))

    def test_embed(self):
        self.script("tls")
        self.script("provision")
        original = (self.root / "windows/tls.ps1").read_bytes()
        verify = (self.root / "windows/tls.verify.ps1").read_bytes()
        for common in ("# 共用\nfunction A { }\n", "# 縮短\n", ""):
            with self.subTest(common):
                self.write(windows_scripts.COMMON, common)
                self.assertEqual(windows_scripts.embed(self.root), ["windows/provision.ps1", "windows/tls.ps1"])
                content = (self.root / "windows/tls.ps1").read_bytes()
                self.assertEqual(
                    content, original.replace(b"common begin\n", b"common begin\n" + common.encode())
                )
                self.assertEqual(windows_scripts.common_section(content.decode("utf-8-sig")), common)
                self.assertEqual(windows_scripts.embed(self.root), [])
            if not common:
                self.assertEqual(content, original)
        self.assertEqual((self.root / "windows/tls.verify.ps1").read_bytes(), verify)
        self.assertEqual(self.files(), [])

    def test_embed_does_not_add_bom(self):
        self.write("windows/tls.ps1", MARKERS, bom=False)
        self.write(windows_scripts.COMMON, "# 共用\n")
        windows_scripts.embed(self.root)
        self.assertNotIn(BOM, (self.root / "windows/tls.ps1").read_bytes())

    def test_embed_rejects_without_writing(self):
        self.script("ipv6")
        self.script("tls")
        original = (self.root / "windows/ipv6.ps1").read_bytes()
        cases = {
            "common 有標記行": ("# a\n" + MARKERS, None),
            "common 不是 LF": ("# a\r\n", None),
            "common 沒有結尾換行": ("# a", None),
            "腳本沒有標記": ("# a\n", "'x'\n"),
            "腳本不是 LF": ("# a\n", MARKERS.replace("\n", "\r\n")),
        }
        for name, (common, script) in cases.items():
            with self.subTest(name):
                self.write(windows_scripts.COMMON, common)
                if script:
                    self.write("windows/tls.ps1", script)
                with self.assertRaises(ScriptError) as caught:
                    windows_scripts.embed(self.root)
                expected = "windows/tls.ps1" if script else windows_scripts.COMMON
                self.assertEqual([p.file for p in caught.exception.problems], [expected])
                self.assertEqual((self.root / "windows/ipv6.ps1").read_bytes(), original)

    def test_embed_remote_desktop(self):
        """只有帶標記的腳本需要第二個區段的原稿，也只有它們改變。"""
        markers = "# provision:remote-desktop begin\n# provision:remote-desktop end\n"
        self.write(windows_scripts.COMMON, "# 共用\n")
        self.script("tls")
        self.assertEqual(windows_scripts.embed(self.root), ["windows/tls.ps1"])
        self.script("accounts", body=markers + "'本文'\n")
        original = (self.root / "windows/accounts.ps1").read_bytes()
        with self.assertRaises(ScriptError) as caught:
            windows_scripts.embed(self.root)
        self.assertEqual([p.file for p in caught.exception.problems], [windows_scripts.REMOTE_DESKTOP])
        self.assertEqual((self.root / "windows/accounts.ps1").read_bytes(), original)

        self.write(windows_scripts.REMOTE_DESKTOP, "# 遠端\n")
        self.assertEqual(windows_scripts.embed(self.root), ["windows/accounts.ps1"])
        text = (self.root / "windows/accounts.ps1").read_bytes().decode("utf-8-sig")
        self.assertEqual(windows_scripts.common_section(text), "# 共用\n")
        self.assertEqual(windows_scripts.remote_desktop_section(text), "# 遠端\n")
        self.assertTrue(text.endswith("end\n'本文'\n"))
        self.assertEqual(windows_scripts.embed(self.root), [])
        self.assertEqual(self.files(), [])

    def test_embed_rejects_incomplete_remote_desktop(self):
        self.write(windows_scripts.COMMON, "# 共用\n")
        self.write(windows_scripts.REMOTE_DESKTOP, "# 遠端\n")
        begin, end = "# provision:remote-desktop begin\n", "# provision:remote-desktop end\n"
        for body in (begin, end, end + begin, begin + end + end):
            with self.subTest(body):
                self.script("accounts", body=body)
                original = (self.root / "windows/accounts.ps1").read_bytes()
                with self.assertRaises(ScriptError) as caught:
                    windows_scripts.embed(self.root)
                self.assertEqual([p.file for p in caught.exception.problems], ["windows/accounts.ps1"])
                self.assertEqual((self.root / "windows/accounts.ps1").read_bytes(), original)

    def test_embed_main(self):
        self.script("tls")
        code, _, err = self.run_main(windows_scripts.embed_main)
        self.assertEqual(code, 1)
        self.assertIn(windows_scripts.COMMON, err)
        self.write(windows_scripts.COMMON, "# 共用\n")
        self.assertEqual(self.run_main(windows_scripts.embed_main), (0, "已更新：windows/tls.ps1\n", ""))
        self.assertEqual(self.run_main(windows_scripts.embed_main), (0, "全部都是最新的\n", ""))


class SyntaxTest(WindowsScriptsTest):
    def test_all_ps1_files(self):
        for path in ("windows/lib/common.ps1", "cases/windows/a.b.setup.ps1", "tools/中文.PS1", "a.txt"):
            self.write(path, "")
        expected = ["cases/windows/a.b.setup.ps1", "tools/中文.PS1", "windows/lib/common.ps1"]
        with mock.patch.object(windows_scripts.subprocess, "run", side_effect=FileNotFoundError):
            self.assertEqual(windows_scripts.all_ps1_files(self.root), expected)

    def test_all_ps1_files_uses_git(self):
        self.write("a.ps1", "")
        self.write("ignored.ps1", "")
        # 已刪除的檔案仍在索引內
        result = subprocess.CompletedProcess([], 0, b"a.ps1\0a.ps1\0deleted.ps1\0b.txt\0", b"")
        with mock.patch.object(windows_scripts.subprocess, "run", return_value=result):
            self.assertEqual(windows_scripts.all_ps1_files(self.root), ["a.ps1"])

    def test_result(self):
        files = ["a.ps1", "b.ps1"]
        text = "version\t5.1\nerror\t1\t3\t缺少 }\nparsed\t2\n"
        self.assertEqual(
            list(map(str, windows_scripts._syntax_result(text, files))), ["b.ps1: windows-syntax: 第 3 行：缺少 }"]
        )
        for bad in ("", "version\t7.4\nparsed\t2\n", "version\t5.1\n", "version\t5.1\nparsed\t1\n"):
            with self.subTest(bad), self.assertRaises(windows_scripts.SyntaxUnavailable):
                windows_scripts._syntax_result(bad, files)

    def test_main_reports_problems(self):
        problem = Problem("a.ps1", "windows-syntax", "第 1 行：x")
        with mock.patch.object(windows_scripts, "syntax", return_value=[problem]):
            code, out, _ = self.run_main(windows_scripts.syntax_main)
        self.assertEqual((code, out.splitlines()[0]), (1, str(problem)))

    def test_fails_when_unavailable(self):
        for platform, reason in {"linux": "只能在 Windows 執行", "win32": "找不到 powershell.exe"}.items():
            with (
                self.subTest(platform),
                mock.patch.object(windows_scripts, "all_ps1_files", return_value=[]),
                mock.patch.object(windows_scripts.sys, "platform", platform),
                mock.patch.object(windows_scripts.shutil, "which", return_value=None),
            ):
                code, out, err = self.run_main(windows_scripts.syntax_main)
                self.assertEqual((code, out), (1, ""))
                self.assertIn(reason, err)

    @unittest.skipUnless(sys.platform == "win32", "需要 Windows PowerShell 5.1（powershell.exe），只在 Windows 執行")
    def test_parser(self):
        self.write("好 的.ps1", "throw '不會執行'\n")
        code, out, err = self.run_main(windows_scripts.syntax_main)
        self.assertEqual((code, out), (0, "語法檢查通過：1 個檔案\n"), err)
        self.write("windows/壞的.ps1", "'中文'\n\nif ($true) {\n")
        code, out, err = self.run_main(windows_scripts.syntax_main)
        self.assertEqual(code, 1, err)
        self.assertRegex(out, r"(?m)^windows/壞的\.ps1: windows-syntax: 第 3 行：\S")
        self.assertNotIn("好 的.ps1:", out)


class ContentTest(WindowsScriptsTest):
    def setUp(self):
        super().setUp()
        for name in ("tls", "ipv6", "provision", "menu"):
            self.script(name)
            self.write(f"cases/windows/{name}.json", "{}\n", bom=False)
            self.write(f"cases/windows/{name}.clean.setup.ps1", "1\n")
            self.write(f"cases/windows/{name}.clean.change.ps1", "2\n")
        self.write(windows_scripts.FLAGS, "{}\n", bom=False)
        self.write(windows_scripts.MENU, "[]\n", bom=False)
        self.write(windows_scripts.COMMON, "# common\n")

    def own(self, name):
        cases = [f"cases/windows/{name}{suffix}" for suffix in (".clean.change.ps1", ".clean.setup.ps1", ".json")]
        return [*cases, f"windows/{name}.ps1", f"windows/{name}.verify.ps1"]

    def test_fingerprint_files(self):
        self.script("tls-extra")
        self.write("cases/windows/tls-extra.clean.setup.ps1", "3\n")
        self.assertEqual(windows_scripts.fingerprint_files(self.root, "tls"), self.own("tls"))
        items = ["windows/tls.ps1", "windows/tls-extra.ps1", "windows/ipv6.ps1"]
        provision = sorted([*self.own("provision"), *items, "windows/flags.json", "windows/menu.json"])
        self.assertEqual(windows_scripts.fingerprint_files(self.root, "provision"), provision)
        self.assertEqual(
            windows_scripts.fingerprint_files(self.root, "menu"), sorted(provision + self.own("menu"))
        )

    def test_fingerprint(self):
        lines = (f"{hashlib.sha256((self.root / p).read_bytes()).hexdigest()}  {p}\n" for p in self.own("tls"))
        original = windows_scripts.fingerprint(self.root, "tls")
        self.assertEqual(original, hashlib.sha256("".join(lines).encode()).hexdigest())
        self.write("cases/windows/ipv6.json", "[]\n")
        self.write(windows_scripts.FLAGS, "[]\n")
        self.assertEqual(windows_scripts.fingerprint(self.root, "tls"), original)
        self.write("cases/windows/tls.clean.change.ps1", "changed\n")
        self.assertNotEqual(windows_scripts.fingerprint(self.root, "tls"), original)

    def test_steps_scripts(self):
        """steps 流程的腳本也是輸入。"""
        self.write("cases/windows/tls.two-users.check.ps1", "4\n")
        self.assertIn("cases/windows/tls.two-users.check.ps1", windows_scripts.fingerprint_files(self.root, "tls"))

    def test_status_uses_own_files_only(self):
        name = "remote-desktop-status"
        provision = windows_scripts.fingerprint_files(self.root, "provision")
        menu = windows_scripts.fingerprint_files(self.root, "menu")
        self.script(name)
        self.write(f"cases/windows/{name}.json", "{}\n", bom=False)
        self.write(f"cases/windows/{name}.clean.setup.ps1", "1\n")
        expected = [f for f in self.own(name) if "change" not in f]
        self.assertEqual(windows_scripts.fingerprint_files(self.root, name), expected)
        self.assertEqual(windows_scripts.fingerprint_files(self.root, "provision"), provision)
        self.assertEqual(windows_scripts.fingerprint_files(self.root, "menu"), menu)

    def test_missing_files(self):
        (self.root / "windows/tls.verify.ps1").unlink()
        (self.root / "cases/windows/tls.json").unlink()
        self.assertEqual(
            windows_scripts.fingerprint_files(self.root, "tls"),
            ["cases/windows/tls.clean.change.ps1", "cases/windows/tls.clean.setup.ps1", "windows/tls.ps1"],
        )
        with self.assertRaises(FileNotFoundError):
            windows_scripts.fingerprint(self.root, "none")

    def test_published_files(self):
        scripts = ["windows/ipv6.ps1", "windows/menu.ps1", "windows/provision.ps1", "windows/tls.ps1"]
        files = sorted([*scripts, "windows/flags.json", "windows/menu.json"])
        self.assertEqual(windows_scripts.published_files(self.root), files)
        self.assertEqual(windows_scripts.release_assets(self.root), scripts)
        lines = [f"{hashlib.sha256((self.root / f).read_bytes()).hexdigest()}  {f}\n" for f in files]
        self.assertEqual(windows_scripts.manifest(self.root), "".join(lines))


class ItemsTest(unittest.TestCase):
    def test_order_and_platforms(self):
        new = ("logon-settings", "accounts", "hide-shutdown", "termwrap", "rds-host")
        self.assertEqual(len(windows_scripts.ITEMS), 12)
        self.assertEqual(windows_scripts.ITEMS[7:], new)
        self.assertEqual(windows_scripts.ENTRIES, ("provision", "menu", "remote-desktop-status"))
        self.assertEqual(tuple(windows_scripts.ITEM_PLATFORMS), new)
        platforms = windows_scripts.load_platforms(Path(__file__).parents[1])
        for name, supported in windows_scripts.ITEM_PLATFORMS.items():
            with self.subTest(name):
                kind = {"termwrap": {"Client"}, "rds-host": {"Server"}}.get(name, {"Client", "Server"})
                self.assertEqual(set(supported), {p for p, s in platforms.items() if s["installation_type"] in kind})

    def test_recorded_fingerprints(self):
        """006 七個項目的內容指紋與實測紀錄相同，紀錄才仍有效。"""
        root = Path(__file__).parents[1]
        for name in windows_scripts.ITEMS[:7]:
            files = sorted((root / "records/windows" / name).glob("vm--*.json"))
            self.assertEqual(len(files), 4, name)
            for file in files:
                with self.subTest(file.name, name=name):
                    recorded = json.loads(file.read_text(encoding="utf-8"))["fingerprint"]
                    self.assertEqual(windows_scripts.fingerprint(root, name), recorded)


class PlatformsTest(WindowsScriptsTest):
    def test_supported_platforms(self):
        self.assertIsNone(windows_scripts.supported_platforms(self.root))
        self.write(windows_scripts.COMMON, "# 共用\n" + PLATFORMS + "function A { }\n")
        expected = {
            "windows-server-2022": {
                "build": 20348,
                "installation_type": "Server",
                "edition_ids": ["ServerStandard", "ServerStandardEval"],
            },
            "windows-11-24h2": {"build": 26100, "installation_type": "Client", "edition_ids": ["Enterprise"]},
        }
        self.assertEqual(windows_scripts.supported_platforms(self.root), expected)

    def test_bad_supported_platforms(self):
        row = PLATFORMS.splitlines(keepends=True)[1]
        cases = {
            "沒有清單": "# 共用\n",
            "空的清單": "$ProvisionPlatforms = @(\n)\n",
            "兩份清單": PLATFORMS + PLATFORMS,
            "重複的系統": PLATFORMS.replace(row, row + row),
            "組建編號不是數字": PLATFORMS.replace("20348", "'20348'"),
            "沒有版次": PLATFORMS.replace("@('Enterprise')", "@()"),
        }
        for name, text in cases.items():
            with self.subTest(name):
                self.write(windows_scripts.COMMON, text)
                self.assertIsNone(windows_scripts.supported_platforms(self.root))

    def test_repo_platforms_file(self):
        platforms = windows_scripts.load_platforms(Path(__file__).parents[1])
        rows = [
            (name, p["build"], p["installation_type"], p["edition_id"], p["firmware"]) for name, p in platforms.items()
        ]
        self.assertEqual(
            rows,
            [
                ("windows-server-2022", 20348, "Server", "ServerStandardEval", "bios"),
                ("windows-server-2025", 26100, "Server", "ServerStandardEval", "bios"),
                ("windows-10-22h2", 19045, "Client", "EnterpriseEval", "bios"),
                ("windows-11-24h2", 26100, "Client", "EnterpriseEval", "uefi-tpm"),
            ],
        )
        for name, platform in platforms.items():
            with self.subTest(name):
                self.assertTrue(platform["image"] and platform["edition"])
                self.assertGreater(platform["evaluation_days"], 0)
                # 量測之後會填入值，所以只檢查格式
                if platform["sha256"] is not None:
                    self.assertRegex(platform["sha256"], r"^[0-9a-f]{64}$")
                self.assertIsInstance(platform["size"], int | None)


if __name__ == "__main__":
    unittest.main()
