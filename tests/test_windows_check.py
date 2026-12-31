"""tools/windows_check.py 的測試。"""

import codecs
import json
import shutil
import tempfile
import unittest
from pathlib import Path

from tools import windows_check
from tools.scripts import ROOT
from tools.windows_scripts import (
    COMMON,
    COMMON_END,
    FLAGS,
    ITEM_PLATFORMS,
    ITEMS,
    MENU,
    PLATFORMS,
    REMOTE_DESKTOP,
    REMOTE_DESKTOP_BEGIN,
    REMOTE_DESKTOP_END,
    REMOTE_DESKTOP_SCRIPTS,
    script_path,
    verify_path,
)

BOM = codecs.BOM_UTF8
# 沒有其他規則依賴內容的 .ps1
SETUP = "cases/windows/tls.download.setup.ps1"


class WindowsCheckTest(unittest.TestCase):
    """每個測試用一份真正 repo 的 Windows 檔案。"""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        for path in ("windows", "cases/windows"):
            shutil.copytree(ROOT / path, self.root / path)
        self.write(PLATFORMS, (ROOT / PLATFORMS).read_bytes())

    def write(self, path, content):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(content if isinstance(content, bytes) else content.encode())

    def read(self, path):
        return (self.root / path).read_bytes()

    def replace(self, path, old, new):
        content = self.read(path)
        self.assertIn(old.encode(), content)
        self.write(path, content.replace(old.encode(), new.encode(), 1))

    def edit_json(self, path, change):
        value = json.loads(self.read(path))
        change(value)
        self.write(path, json.dumps(value, ensure_ascii=False))

    def found(self, code=None):
        """(檔案, 代號, 原因)；指定 code 時只留那一項規則。"""
        return [tuple(p) for p in windows_check.check(self.root) if code in (None, p.code)]

    def assert_found(self, file, code, text):
        found = self.found(code)
        self.assertTrue(any(f == file and text in reason for f, _, reason in found), found)


class RepoTest(WindowsCheckTest):
    def test_repo_has_no_problems(self):
        self.assertEqual(windows_check.check(ROOT), [])

    def test_copy_has_no_problems(self):
        self.assertEqual(self.found(), [])


class EncodingTest(WindowsCheckTest):
    def test_violations(self):
        original = self.read(SETUP)
        cases = {
            "沒有 UTF-8 BOM": original.removeprefix(BOM),
            "多個 UTF-8 BOM": BOM + original,
            "不是合法的 UTF-8": original + b"# \xff\n",
            "不能有 CR": original.replace(b"\n", b"\r\n"),
        }
        for text, content in cases.items():
            with self.subTest(text):
                self.write(SETUP, content)
                self.assert_found(SETUP, "windows-encoding", text)

    def test_files_outside_windows(self):
        self.write("tools/x.ps1", "1\n")
        self.assert_found("tools/x.ps1", "windows-encoding", "BOM")


class HeaderAndCommonTest(WindowsCheckTest):
    def test_header(self):
        self.replace("windows/power.ps1", "Set-StrictMode -Version Latest\n", "")
        self.assertEqual({(f, c) for f, c, _ in self.found()}, {("windows/power.ps1", "windows-header")})

    def test_common_section_differs(self):
        self.replace("windows/power.ps1", "# provision:common end", "# x\n# provision:common end")
        self.assertEqual([(f, c) for f, c, _ in self.found()], [("windows/power.ps1", "windows-common")])

    def test_common_section_missing(self):
        self.replace("windows/power.ps1", "# provision:common end", "")
        self.assert_found("windows/power.ps1", "windows-common", "沒有完整的共用區段")

    def test_common_source_invalid(self):
        self.write(COMMON, self.read(COMMON).removesuffix(b"\n"))
        self.assert_found(COMMON, "windows-common", "換行")
        (self.root / COMMON).unlink()
        self.assert_found(COMMON, "windows-common", "檔案不存在")


class RemoteDesktopTest(WindowsCheckTest):
    def setUp(self):
        super().setUp()
        # 副本不含 repo 已有的使用者，各測試自行建立
        for name in REMOTE_DESKTOP_SCRIPTS:
            (self.root / script_path(name)).unlink(missing_ok=True)

    def add_script(self, name, section=None):
        """以 power.ps1 為底，在共用區段之後加上遠端桌面區段。"""
        if section is None:
            section = self.read(REMOTE_DESKTOP).removeprefix(BOM)
        end = f"{COMMON_END}\n".encode()
        block = f"{REMOTE_DESKTOP_BEGIN}\n".encode() + section + f"{REMOTE_DESKTOP_END}\n".encode()
        content = self.read("windows/power.ps1")
        self.assertIn(end, content)
        self.write(script_path(name), content.replace(end, end + block, 1))

    def test_same_section(self):
        for name in REMOTE_DESKTOP_SCRIPTS:
            self.add_script(name)
        self.assertEqual(self.found("windows-common"), [])

    def test_section_differs(self):
        self.add_script("accounts", b"# x\n")
        reason = f"遠端桌面區段與 {REMOTE_DESKTOP} 不同，請執行 tools embed"
        self.assertEqual(self.found("windows-common"), [("windows/accounts.ps1", "windows-common", reason)])

    def test_section_missing(self):
        self.write("windows/accounts.ps1", self.read("windows/power.ps1"))
        self.assertEqual(
            self.found("windows-common"), [("windows/accounts.ps1", "windows-common", "沒有完整的遠端桌面區段")]
        )

    def test_section_in_other_script(self):
        self.add_script("power")
        expected = [("windows/power.ps1", "windows-common", "不得有遠端桌面區段")]
        self.assertEqual(self.found("windows-common"), expected)

    def test_single_marker_in_other_script(self):
        self.write("windows/tls.ps1", self.read("windows/tls.ps1") + f"{REMOTE_DESKTOP_BEGIN}\n".encode())
        self.assert_found("windows/tls.ps1", "windows-common", "不得有遠端桌面區段")

    def test_section_position(self):
        self.add_script("accounts")
        self.replace("windows/accounts.ps1", REMOTE_DESKTOP_BEGIN, f"\n{REMOTE_DESKTOP_BEGIN}")
        reason = f"{REMOTE_DESKTOP_BEGIN} 必須是 {COMMON_END} 的下一行"
        self.assertEqual(self.found("windows-common"), [("windows/accounts.ps1", "windows-common", reason)])

    def test_source_missing(self):
        self.add_script("accounts")
        (self.root / REMOTE_DESKTOP).unlink()
        self.assertEqual(self.found("windows-common"), [(REMOTE_DESKTOP, "windows-common", "檔案不存在")])

    def test_source_and_users_missing(self):
        (self.root / REMOTE_DESKTOP).unlink()
        self.assertEqual(self.found("windows-common"), [])

    def test_source_invalid_without_users(self):
        self.write(REMOTE_DESKTOP, self.read(REMOTE_DESKTOP).removesuffix(b"\n"))
        self.assert_found(REMOTE_DESKTOP, "windows-common", "換行")


class ItemsTest(WindowsCheckTest):
    def add_item(self, name, platforms=None, flag=None):
        """在副本加入或覆寫一個項目；內容只保證 windows-items 需要的部分。"""
        if platforms is None:
            platforms = ITEM_PLATFORMS.get(name, ITEM_PLATFORMS["accounts"])
        if flag is None:
            flag = name not in windows_check.DISABLED
        self.add_files(name)
        self.edit_json(FLAGS, lambda flags: flags.update({name: flag}))

        def change(menu):
            menu[:] = [e for e in menu if e["name"] != name]
            menu.append({"name": name, "summary": "x", "platforms": list(platforms)})
            # 依套用順序排列，才不會多出順序的問題；不認得的項目排在最後
            menu.sort(key=lambda e: ITEMS.index(e["name"]) if e["name"] in ITEMS else len(ITEMS))

        self.edit_json(MENU, change)

    def add_files(self, name):
        self.write(script_path(name), "# provision:summary x\n# provision:reboot no\n")
        self.write(verify_path(name), "1\n")
        self.write(f"cases/windows/{name}.json", "{}")

    def test_new_items(self):
        for name in ITEM_PLATFORMS:
            self.add_item(name)
        self.add_files("remote-desktop-status")
        self.assertEqual(self.found("windows-items"), [])

    def test_disabled_flag_must_be_false(self):
        for name in ("termwrap", "rds-host"):
            with self.subTest(name):
                self.add_item(name, flag=True)
                reason = f"項目 {name} 的旗標必須是 false"
                self.assertEqual(self.found("windows-items"), [(FLAGS, "windows-items", reason)])
                # 改回正確的值，下一個項目才只有自己的問題
                self.add_item(name)

    def test_new_item_flag_must_be_true(self):
        self.add_item("accounts", flag=False)
        self.assertEqual(self.found("windows-items"), [(FLAGS, "windows-items", "項目 accounts 的旗標必須是 true")])

    def test_item_platforms(self):
        every = ITEM_PLATFORMS["accounts"]
        for name, wrong in (
            ("termwrap", every),
            ("termwrap", ITEM_PLATFORMS["termwrap"][:1]),
            ("rds-host", ITEM_PLATFORMS["termwrap"]),
            ("accounts", every[:-1]),
        ):
            with self.subTest(name=name, platforms=wrong):
                self.add_item(name, wrong)
                reason = f"項目 {name} 的 platforms 必須是 {'、'.join(ITEM_PLATFORMS[name])}"
                self.assertEqual(self.found("windows-items"), [(MENU, "windows-items", reason)])
                # 順序不拘
                self.add_item(name, ITEM_PLATFORMS[name][::-1])
                self.assertEqual(self.found("windows-items"), [])

    def test_item_order(self):
        names = ("accounts", "termwrap", "rds-host")
        for name in names:
            self.add_item(name)
        entries = {e["name"]: e for e in json.loads(self.read(MENU))}
        others = [e for n, e in entries.items() if n not in names]
        cases = (
            (("termwrap", "accounts", "rds-host"), "accounts 必須在 termwrap 之前"),
            (("accounts", "rds-host", "termwrap"), "termwrap 必須在 rds-host 之前"),
            # 只比對存在的
            (("rds-host", "accounts"), "accounts 必須在 rds-host 之前"),
        )
        for order, text in cases:
            with self.subTest(order):
                self.write(MENU, json.dumps(others + [entries[n] for n in order], ensure_ascii=False))
                self.assert_found(MENU, "windows-items", f"項目 {text}")

    def test_unknown_item(self):
        self.add_item("extra")
        self.assertEqual(self.found("windows-items"), [("windows/extra.ps1", "windows-items", "不認得的項目 extra")])

    def test_removed_flag(self):
        self.edit_json(FLAGS, lambda flags: flags.pop("tls"))
        self.assertEqual(self.found(), [(FLAGS, "windows-items", "缺少項目 tls 的旗標")])

    def test_removed_menu_entry(self):
        self.edit_json(MENU, lambda menu: menu.remove(next(e for e in menu if e["name"] == "tls")))
        self.assertEqual(self.found(), [(MENU, "windows-items", "缺少項目 tls 的選單元素")])

    def test_removed_script(self):
        # 由 cases 回報，不重複
        (self.root / "windows/tls.ps1").unlink()
        self.assertEqual(self.found(), [("cases/windows/tls.json", "cases", "沒有對應的腳本 windows/tls.ps1")])

    def test_removed_verify_script(self):
        for name in ("tls", "provision", "menu"):
            path = f"windows/{name}.verify.ps1"
            with self.subTest(name):
                content = self.read(path)
                (self.root / path).unlink()
                self.assertEqual(self.found(), [(path, "windows-items", f"缺少項目 {name} 的驗證腳本")])
                self.write(path, content)

    def test_removed_case_file(self):
        (self.root / "cases/windows/provision.json").unlink()
        found = self.found()
        self.assertEqual({code for _, code, _ in found}, {"cases"})
        self.assert_found("cases/windows/provision.json", "cases", "缺少 windows/provision.ps1 的案例檔")

    def test_removed_script_and_case_file(self):
        (self.root / "windows/tls.ps1").unlink()
        (self.root / "cases/windows/tls.json").unlink()
        self.assert_found("windows/tls.ps1", "windows-items", "缺少項目 tls 的腳本")
        self.assert_found("cases/windows/tls.json", "windows-items", "缺少項目 tls 的案例檔")

    def test_removed_entry_point(self):
        for path in ("windows/menu.ps1", "windows/menu.verify.ps1", "cases/windows/menu.json"):
            (self.root / path).unlink()
        self.assertEqual(
            {f for f, _, _ in self.found("windows-items")},
            {"windows/menu.ps1", "windows/menu.verify.ps1", "cases/windows/menu.json"},
        )

    def test_item_only_in_flags(self):
        self.edit_json(FLAGS, lambda flags: flags.update(extra=True))
        self.assertEqual(self.found(), [("windows/extra.ps1", "windows-items", "不認得的項目 extra")])

    def test_entry_point_in_flags_and_menu(self):
        self.edit_json(FLAGS, lambda flags: flags.update(provision=True))
        self.edit_json(MENU, lambda menu: menu.append({**menu[0], "name": "menu", "summary": "x"}))
        self.assert_found(FLAGS, "windows-items", "provision 是整批入口或選單，不得出現在旗標")
        self.assert_found(MENU, "windows-items", "menu 是整批入口或選單，不得出現在選單元素")

    def test_flag_is_not_true(self):
        for value in (False, 1, "true"):
            with self.subTest(value):
                self.edit_json(FLAGS, lambda flags: flags.update(tls=value))
                self.assertEqual(self.found(), [(FLAGS, "windows-items", "項目 tls 的旗標必須是 true")])

    def test_menu_entries(self):
        original = self.read(MENU)
        cases = {
            "必須恰有": lambda menu: menu[0].update(extra=1),
            "summary 與 windows/7zip.ps1 的檔頭不同": lambda menu: menu[0].update(summary="x"),
            "至少一個系統識別字": lambda menu: menu[0].update(platforms=[]),
            "不認得的系統：windows-7": lambda menu: menu[0].update(platforms=["windows-7"]),
            "platforms 有重複的值": lambda menu: menu[0].update(platforms=menu[0]["platforms"] * 2),
            "項目 7zip 重複": lambda menu: menu.append(menu[0]),
            "name 必須是非空字串": lambda menu: menu.append({**menu[0], "name": 1}),
            "必須是物件": lambda menu: menu.append("tls"),
            "openssh 必須在 windows-update 之前": lambda menu: menu.reverse(),
        }
        for text, change in cases.items():
            with self.subTest(text):
                self.write(MENU, original)
                self.edit_json(MENU, change)
                self.assert_found(MENU, "windows-items", text)

    def test_broken_files(self):
        cases = {
            "檔案不存在": None,
            "不是 UTF-8": b"\xff",
            "不是有效的 JSON": b"{",
            "必須是": b"1",
        }
        for path in (FLAGS, MENU):
            original = self.read(path)
            for text, content in cases.items():
                with self.subTest(path=path, text=text):
                    if content is None:
                        (self.root / path).unlink()
                    else:
                        self.write(path, content)
                    # 只回報檔案本身，不把每個項目都列為缺少
                    found = self.found("windows-items")
                    self.assertEqual([f for f, _, _ in found], [path])
                    self.assertIn(text, found[0][2])
            self.write(path, original)


class ForbiddenTest(WindowsCheckTest):
    def reasons(self, line):
        self.write(SETUP, BOM + f"1\n{line}\n".encode())
        return [(file, reason) for file, _, reason in self.found("windows-forbidden")]

    def test_commands(self):
        lines = (
            "$a = Read-Host '名稱'",
            "read-host",
            "pause",
            "cmd.exe /c pause",
            "$null = $Host.UI.RawUI.ReadKey()",
            "[Console]::ReadLine()",
            "[System.Console]::In.ReadLine()",
            "$Host.UI.ReadLine()",
            "$Host.UI.PromptForChoice('a', 'b', $c, 0)",
            "Get-Process | Out-GridView",
            "Show-Command",
            "$c = Get-Credential",
            "[Windows.Forms.MessageBox]::Show('x')",
            "$form.ShowDialog()",
            "Restart-Computer -Force",
            "Stop-Computer",
            "shutdown.exe /r /t 0",
            "# 之後 shutdown",
            "wusa.exe x.msu /quiet /reboot",
            "msiexec.exe /i x.msi /forcerestart",
            "Add-WindowsFeature Web-Server -Restart",
        )
        for line in lines:
            with self.subTest(line):
                found = self.reasons(line)
                self.assertEqual({file for file, _ in found}, {SETUP})
                self.assertIn("第 2 行", found[0][1])

    def test_tampering(self):
        cases = (
            (r"reg.exe delete 'HKLM\SYSTEM\x\Terminal Server\RCM\GracePeriod' /f", "RCM\\GracePeriod"),
            (r"$key = 'rcm\\graceperiod'", "RCM\\GracePeriod"),
            ("$key = 'x/RCM/GracePeriod'", "RCM\\GracePeriod"),
            ("Set-MpPreference -DisableRealtimeMonitoring $true", "Set-MpPreference"),
            ("add-mppreference -ExclusionPath C:\\", "Add-MpPreference"),
            ("takeown /f x", "takeown"),
            ("& takeown.exe /f x", "takeown"),
        )
        for line, label in cases:
            with self.subTest(line):
                reason = f"第 2 行：不得更動防毒、檔案擁有權或 RDS 寬限期（{label}）"
                self.assertEqual(self.reasons(line), [(SETUP, reason)])

    def test_allowed(self):
        lines = (
            "$process.StandardOutput.ReadToEnd()",
            "[IO.File]::ReadAllLines($path)",
            "powershell.exe -NoProfile -NonInteractive -File x.ps1",
            "# 不需要重開機",
            "msiexec.exe /i x.msi /qn /norestart",
            "Restart-Service -Name 'sshd'",
            "Read-ProvisionResult $file",
            "$redirected = [Console]::IsOutputRedirected",
            "Get-MpPreference",
            "$takeOwnership = $true",
            "Get-Item 'HKLM:\\SYSTEM\\x\\Terminal Server\\RCM'",
        )
        for line in lines:
            with self.subTest(line):
                self.assertEqual(self.reasons(line), [])

    def test_rdp_multi_session(self):
        for path in ("windows/menu.json", SETUP, "cases/windows/x.txt"):
            with self.subTest(path):
                content = self.read(path) if (self.root / path).exists() else b""
                self.write(path, content + b"\n# rdpMultiSession\n")
                self.assert_found(path, "windows-forbidden", "內容不得含有 RDPMultiSession")
                self.write(path, content)
        self.write("windows/sub/RDPMultiSession.txt", "")
        self.assert_found("windows/sub/RDPMultiSession.txt", "windows-forbidden", "檔名")


class PlatformsTest(WindowsCheckTest):
    def test_platforms_file(self):
        original = self.read(PLATFORMS)
        name = "windows-10-22h2"
        cases = {
            f"沒有 {COMMON} 支援的系統 {name}": (PLATFORMS, lambda p: p.pop(name)),
            "系統 windows-7": (COMMON, lambda p: p.update({"windows-7": p[name]})),
            f"{name} 的 build": (PLATFORMS, lambda p: p[name].update(build="19045")),
            f"{name} 的 installation_type": (PLATFORMS, lambda p: p[name].update(installation_type="Server")),
            f"{name} 的 edition_id": (PLATFORMS, lambda p: p[name].update(edition_id="Core")),
        }
        for text, (file, change) in cases.items():
            with self.subTest(text):
                self.write(PLATFORMS, original)
                self.edit_json(PLATFORMS, lambda value: change(value["platforms"]))
                self.assert_found(file, "windows-platforms", text)

    def test_unreadable(self):
        for content in (b"{", b"\xff", b"[]", b"{}", b'{"platforms": {"a": 1}}'):
            with self.subTest(content):
                self.write(PLATFORMS, content)
                self.assert_found(PLATFORMS, "windows-platforms", "無法讀取")
        (self.root / PLATFORMS).unlink()
        self.assert_found(PLATFORMS, "windows-platforms", "檔案不存在")

    def test_no_supported_list(self):
        self.replace(COMMON, "$ProvisionPlatforms = @(", "$Other = @(")
        self.assert_found(COMMON, "windows-platforms", "$ProvisionPlatforms")


class BinaryTest(WindowsCheckTest):
    def test_suffix(self):
        for path in ("a/setup.EXE", "lib.dll", "tools/x.msi", "images/x.iso", "x.so"):
            with self.subTest(path):
                self.write(path, "文字\n")
                self.assert_found(path, "binary", "副檔名")

    def test_magic(self):
        heads = (
            b"MZ\x90\x00",
            b"\x7fELF\x02",
            b"\xcf\xfa\xed\xfe",
            bytes.fromhex("D0CF11E0A1B11AE1"),
            b"MSCF\0\0",
            b"!<arch>\n",
            b"\xed\xab\xee\xdb",
        )
        for head in heads:
            with self.subTest(head):
                self.write("docs/data.txt", head + b"\0" * 8)
                self.assert_found("docs/data.txt", "binary", "開頭是")


class CasesTest(WindowsCheckTest):
    def test_case_problems_are_included(self):
        self.write("cases/windows/notes.txt", "")
        self.assertEqual(self.found(), [("cases/windows/notes.txt", "cases", "不認得的檔案")])

    def test_broken_case_file(self):
        self.write("cases/windows/tls.json", "{")
        self.assert_found("cases/windows/tls.json", "cases", "JSON")


class BrokenRepoTest(WindowsCheckTest):
    def test_reports_everything_at_once(self):
        self.write(FLAGS, b"\xff")
        self.write(PLATFORMS, b"{")
        self.write(SETUP, b"\xff\r\n")
        (self.root / COMMON).unlink()
        (self.root / "windows/directory.ps1").mkdir()
        codes = {code for _, code, _ in self.found()}
        expected = {"windows-encoding", "windows-header", "windows-common", "windows-items", "windows-platforms", "cases"}
        self.assertLessEqual(expected, codes)

    def test_empty_directory(self):
        with tempfile.TemporaryDirectory() as directory:
            codes = {p.code for p in windows_check.check(Path(directory))}
        self.assertEqual(codes, {"windows-common", "windows-items", "windows-platforms"})


if __name__ == "__main__":
    unittest.main()
