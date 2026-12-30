"""windows/lib/common.ps1 的原值記錄與狀態轉換（specs/006-windows-system-settings/data-model.md）。

以一支示範用的設定腳本操作 HKCU 的測試機碼；狀態目錄與狀態機碼也換成這次專用的位置，不連網。
狀態目錄只允許 SYSTEM 與 Administrators，所以 Windows 上必須以系統管理員執行；權限不足時測試失敗而不是略過，
訊息含「需要以系統管理員或 SYSTEM 執行」。
"""

import contextlib
import hashlib
import json
import subprocess
import tempfile
import unittest
from collections.abc import Callable
from datetime import datetime, timedelta, timezone
from pathlib import Path

from tests import support, windows_support
from tools import windows_scripts

# winreg 的型別代碼；winreg 只能在 Windows 匯入
REG_SZ, REG_DWORD, REG_MULTI_SZ = 1, 4, 7
VERSION = "1.2.3"

# 測試機碼的內容；None 表示值不存在
ORIGINAL = {"Number": (5, REG_DWORD), "Lines": (["alpha"], REG_MULTI_SZ), "Added": None}
APPLIED = {"Number": (1, REG_DWORD), "Lines": (["one", "two"], REG_MULTI_SZ), "Added": ("yes", REG_SZ)}
DEFAULT = {"Number": (9, REG_DWORD), "Lines": (["default"], REG_MULTI_SZ), "Added": None}
CHANGED = {"Number": (8, REG_DWORD), "Lines": (["beta"], REG_MULTI_SZ), "Added": None}

APPLY_DONE = "已套用 demo"
APPLY_SKIPPED = "已經是預期狀態"
RESTORE_DONE = "已還原 demo"
RESTORE_DEFAULT = "已還原 demo；原值記錄遺失或損壞，使用 Windows 預設值"
NEVER_APPLIED = "沒有套用過"
ALREADY_RESTORED = "已經還原過"
APPLY_WARNING = "警告：原值記錄遺失或損壞，不重寫記錄；之後還原會使用預設值"
RESTORE_WARNING = "警告：原值記錄遺失或損壞，改用 Windows 預設值"

# TEST_MODE 決定在哪裡失敗或略過。印出的 prepare、apply、restore、installed= 讓測試確認執行了哪些部分
BODY = r"""
$Key = '@KEY@'
$Mode = [string]$env:TEST_MODE

function Get-DemoInstalled { "installed=[$(@(Get-ProvisionInstalled) -join ',')]" }

$Item = @{
    Name         = 'demo'
    Action       = $Action
    Version      = $Version
    ReadOriginal = {
        @{
            number = Get-ProvisionRegistryValue $script:Key 'Number'
            lines  = Get-ProvisionRegistryValue $script:Key 'Lines'
            added  = Get-ProvisionRegistryValue "$script:Key\Sub\Deep" 'Added'
        }
    }
    TestApplied  = {
        Write-ProvisionLine (Get-DemoInstalled)
        $wanted = @(
            (New-ProvisionRegistrySnapshot $script:Key 'Number' 'DWord' '1')
            (New-ProvisionRegistrySnapshot $script:Key 'Lines' 'MultiString' @('one', 'two'))
            (New-ProvisionRegistrySnapshot "$script:Key\Sub\Deep" 'Added' 'String' 'yes')
        )
        foreach ($value in $wanted) {
            if (-not (Test-ProvisionRegistryValue $value)) { "$($value.name) 不符" }
        }
    }
    SkipApply    = { if ($script:Mode -eq 'skip') { '測試略過' } }
    Prepare      = {
        Write-ProvisionLine 'prepare'
        if ($script:Mode -eq 'prepare-fail') { Stop-Provision 6 '準備失敗' }
        'ready'
    }
    Apply        = {
        param($original, $prepared)
        $number = if ($null -eq $original) { 'none' } else { $original.number.data }
        Write-ProvisionLine "apply original=$number prepared=$prepared"
        if (@(Get-ProvisionInstalled) -notcontains 'demo') {
            Set-ProvisionInstalled (@(Get-ProvisionInstalled) + 'demo')
        }
        Set-ProvisionRegistryValue $script:Key 'Number' 'DWord' 1
        if ($script:Mode -eq 'apply-fail') { Stop-Provision 7 '套用中斷' }
        Set-ProvisionRegistryValue $script:Key 'Lines' 'MultiString' @('one', 'two')
        Set-ProvisionRegistryValue "$script:Key\Sub\Deep" 'Added' 'String' 'yes'
    }
    Restore      = {
        param($original, $isDefault)
        Write-ProvisionLine "restore default=$isDefault $(Get-DemoInstalled)"
        Restore-ProvisionRegistryValue $original.number
        if ($script:Mode -eq 'restore-fail') { Stop-Provision 8 '還原中斷' }
        Restore-ProvisionRegistryValue $original.lines
        Restore-ProvisionRegistryValue $original.added
    }
    TestRestored = {
        param($original, $isDefault)
        foreach ($name in 'number', 'lines', 'added') {
            if (-not (Test-ProvisionRegistryValue $original.$name)) { "$name 與原值不同" }
        }
    }
}
"""
GET_DEFAULT = r"""
$Item.GetDefault = {
    param($platform)
    if ($script:Mode -ne 'no-default' -and $platform -eq '@PLATFORM@') {
        @{
            number = New-ProvisionRegistrySnapshot $script:Key 'Number' 'DWord' '9'
            lines  = New-ProvisionRegistrySnapshot $script:Key 'Lines' 'MultiString' @('default')
            added  = New-ProvisionRegistrySnapshot "$script:Key\Sub\Deep" 'Added' -MissingFrom "$script:Key\Sub"
        }
    }
}
"""


def demo_script(target: str, variables: dict[str, str], default: bool = True) -> str:
    """示範用的設定腳本；default=False 時不提供 GetDefault。"""
    body = BODY + (GET_DEFAULT if default else "") + "Invoke-ProvisionItem @Item\n"
    body = body.replace("@KEY@", target).replace("@PLATFORM@", windows_support.PLATFORM)
    return windows_support.script(body, variables=variables)


# ---- 登錄；路徑都是 'HKCU\...' ----


def open_key(path: str, write: bool = False):
    import winreg

    access = winreg.KEY_WOW64_64KEY | winreg.KEY_READ | (winreg.KEY_WRITE if write else 0)
    return winreg.OpenKey(winreg.HKEY_CURRENT_USER, path.removeprefix("HKCU\\"), 0, access)


def key_exists(path: str) -> bool:
    try:
        open_key(path).Close()
    except FileNotFoundError:
        return False
    return True


def read_value(path: str, name: str) -> tuple | None:
    """值與型別；機碼或值不存在時是 None。"""
    import winreg

    try:
        with open_key(path) as key:
            return winreg.QueryValueEx(key, name)
    except FileNotFoundError:
        return None


def write_value(path: str, name: str, value: object, kind: int) -> None:
    import winreg

    access = winreg.KEY_WOW64_64KEY | winreg.KEY_WRITE
    with winreg.CreateKeyEx(winreg.HKEY_CURRENT_USER, path.removeprefix("HKCU\\"), 0, access) as key:
        winreg.SetValueEx(key, name, 0, kind, value)


def delete_value(path: str, name: str) -> None:
    import winreg

    with open_key(path, write=True) as key:
        winreg.DeleteValue(key, name)


def delete_key(path: str) -> None:
    """刪除沒有子機碼的機碼；不存在時不做事。"""
    import winreg

    with contextlib.suppress(FileNotFoundError):
        winreg.DeleteKeyEx(winreg.HKEY_CURRENT_USER, path.removeprefix("HKCU\\"), winreg.KEY_WOW64_64KEY)


def describe(process: subprocess.CompletedProcess) -> str:
    return f"結束碼：{process.returncode}\nstdout:\n{process.stdout}\nstderr:\n{process.stderr}"


@windows_support.powershell_only
class StateTest(unittest.TestCase):
    def setUp(self) -> None:
        system = self.enterContext(windows_support.temporary_key(windows_support.SUPPORTED_SYSTEM))
        self.target = self.enterContext(windows_support.temporary_key())
        # 使用下一層的機碼，才能確認腳本沒有建立它
        self.state_key = self.enterContext(windows_support.temporary_key()) + r"\state"
        self.item_key = self.state_key + r"\demo"

        # 狀態目錄的權限由腳本改過，刪除不了時不影響測試結果
        temporary = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        directory = Path(self.enterContext(temporary)).resolve()
        self.state_directory = directory / "provision" / "state"
        self.record = self.state_directory / "demo.json"
        self.pending = self.state_directory / "demo.json.pending"
        self.result = directory / "result.json"
        self.variables = {
            windows_support.STATE_DIRECTORY: str(self.state_directory),
            windows_support.STATE_KEY: self.state_key,
            windows_support.SYSTEM_KEY: system,
        }

        # 版本已決定的目錄：不連網，也不比對自己的內容
        self.run_directory = directory / "run"
        self.run_directory.mkdir()
        (self.run_directory / "VERSION").write_bytes(f"{VERSION}\n指定\n".encode())
        (self.run_directory / "SHA256SUMS").write_bytes(f"{'0' * 64}  windows/demo.ps1\n".encode())
        self._write_script()
        self._write_target(ORIGINAL)

    # ---- 準備與執行 ----

    def _write_script(self, default: bool = True) -> None:
        text = demo_script(self.target, self.variables, default)
        (self.run_directory / "demo.ps1").write_bytes(text.encode())

    def _write_target(self, values: dict[str, tuple | None]) -> None:
        """把測試機碼設成 values；沒有 Added 時連同它的機碼一起刪除。"""
        for name in ("Number", "Lines"):
            write_value(self.target, name, *values[name])
        if values["Added"]:
            write_value(rf"{self.target}\Sub\Deep", "Added", *values["Added"])
        else:
            delete_key(rf"{self.target}\Sub\Deep")
            delete_key(rf"{self.target}\Sub")

    def _run(self, action: str, result: str, reason: str, *, mode: str = "", exit_code: int = 0) -> list[str]:
        """執行一次並核對結束碼、結果檔與輸出的結果；回傳 stdout 的每一行。"""
        self.result.unlink(missing_ok=True)
        process = windows_support.run_script(
            self.run_directory / "demo.ps1",
            [action],
            server=None,
            env={
                "PROVISION_RUN_DIR": str(self.run_directory),
                "PROVISION_RESULT_FILE": str(self.result),
                "TEST_MODE": mode,
            },
        )
        detail = describe(process)
        self.assertEqual(process.returncode, exit_code, detail)
        self.assertTrue(self.result.is_file(), detail)
        self.assertEqual(
            json.loads(self.result.read_bytes().decode("utf-8")), {"result": result, "reason": reason}, detail
        )
        lines = process.stdout.splitlines()
        if result == "失敗":
            self.assertEqual(process.stderr.splitlines(), [f"錯誤：{reason}"], detail)
        else:
            self.assertEqual(process.stderr, "", detail)
            self.assertIn(f"{result}：{reason}", lines, detail)
        return lines

    def _interrupt_apply(self) -> None:
        """套用到一半失敗：只改了 Number，狀態停在 applying。"""
        self._run("apply", "失敗", "套用中斷", mode="apply-fail", exit_code=7)
        self._check_target(ORIGINAL | {"Number": APPLIED["Number"]})
        self._check_state("applying", ["demo"])

    # ---- 核對 ----

    def _state(self, name: str) -> object:
        value = read_value(self.item_key, name)
        return value[0] if value else None

    def _check_target(self, expected: dict[str, tuple | None]) -> None:
        actual = {name: read_value(self.target, name) for name in ("Number", "Lines")}
        actual["Added"] = read_value(rf"{self.target}\Sub\Deep", "Added")
        self.assertEqual(actual, expected)
        # 原本不存在的機碼也要刪除，不留下空的
        self.assertEqual(key_exists(rf"{self.target}\Sub"), expected["Added"] is not None)

    def _check_state(self, status: str, installed: list[str]) -> None:
        self.assertEqual(read_value(self.item_key, "Status"), (status, REG_SZ))
        self.assertEqual(read_value(self.item_key, "Version"), (VERSION, REG_SZ))
        value = read_value(self.item_key, "Installed")
        assert value is not None
        self.assertEqual(value[1], REG_MULTI_SZ)
        # 空的 REG_MULTI_SZ 可能讀成一個空字串
        self.assertEqual([name for name in value[0] if name], installed)

    def _check_restored(self, expected: dict[str, tuple | None]) -> None:
        self._check_target(expected)
        self._check_state("restored", [])
        self.assertFalse(self.record.exists())
        self.assertFalse(self.pending.exists())

    def _check_no_state(self) -> None:
        self.assertFalse(key_exists(self.state_key))
        self.assertFalse(self.state_directory.parent.exists())

    def _check_record(self, values: dict[str, tuple | None]) -> bytes:
        """記錄檔的每個欄位與雜湊；values 是當時的原值，不含 Added。回傳檔案內容。"""
        content = self.record.read_bytes()
        self.assertEqual(read_value(self.item_key, "RecordSha256"), (hashlib.sha256(content).hexdigest(), REG_SZ))
        self.assertFalse(self.pending.exists())

        record = json.loads(content.decode("utf-8"))
        recorded_at = datetime.strptime(record.pop("recorded_at"), "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        self.assertLess(abs(datetime.now(timezone.utc) - recorded_at), timedelta(minutes=30))
        number, lines = values["Number"], values["Lines"]
        assert number and lines
        existing = {"path": self.target, "exists": True, "missing_from": ""}
        self.assertEqual(
            record,
            {
                "schema": 1,
                "item": "demo",
                "platform": windows_support.PLATFORM,
                "original": {
                    "number": existing | {"name": "Number", "kind": "DWord", "data": str(number[0])},
                    # 只有一個元素時仍是陣列
                    "lines": existing | {"name": "Lines", "kind": "MultiString", "data": lines[0]},
                    "added": {
                        "path": rf"{self.target}\Sub\Deep",
                        "name": "Added",
                        "exists": False,
                        "kind": "",
                        "data": None,
                        "missing_from": rf"{self.target}\Sub",
                    },
                },
            },
        )
        return content

    # ---- 沒有狀態 ----

    def test_restore_without_state(self) -> None:
        """從未套用時還原略過，不建立狀態。"""
        lines = self._run("restore", "略過", NEVER_APPLIED)
        self.assertEqual(lines, [f"略過：{NEVER_APPLIED}"])
        self._check_target(ORIGINAL)
        self._check_no_state()

    def test_stopped_before_recording(self) -> None:
        """SkipApply 略過或 Prepare 失敗時，不建立狀態也不改動。"""
        lines = self._run("apply", "略過", "測試略過", mode="skip")
        self.assertEqual(lines, ["略過：測試略過"])
        self._check_no_state()

        lines = self._run("apply", "失敗", "準備失敗", mode="prepare-fail", exit_code=6)
        self.assertEqual(lines, ["installed=[]", "prepare"])
        self._check_target(ORIGINAL)
        self._check_no_state()

    # ---- 記錄有效 ----

    def test_apply_and_restore(self) -> None:
        """套用、重複套用、補做與還原；原值只記錄一次。"""
        lines = self._run("apply", "成功", APPLY_DONE)
        self.assertEqual(
            lines,
            ["installed=[]", "prepare", "apply original=5 prepared=ready", "installed=[demo]", f"成功：{APPLY_DONE}"],
        )
        self._check_target(APPLIED)
        self._check_state("applied", ["demo"])
        content = self._check_record(ORIGINAL)

        lines = self._run("apply", "略過", APPLY_SKIPPED)
        self.assertEqual(lines, ["installed=[demo]", f"略過：{APPLY_SKIPPED}"])
        self._check_state("applied", ["demo"])
        self.assertEqual(self._check_record(ORIGINAL), content)

        # 套用後被改動：補做，但不把改動後的值當成原值
        write_value(self.target, "Number", 3, REG_DWORD)
        lines = self._run("apply", "成功", APPLY_DONE)
        self.assertIn("apply original=5 prepared=ready", lines)
        self._check_target(APPLIED)
        self._check_state("applied", ["demo"])
        self.assertEqual(self._check_record(ORIGINAL), content)

        lines = self._run("restore", "成功", RESTORE_DONE)
        self.assertEqual(lines, ["restore default=False installed=[demo]", f"成功：{RESTORE_DONE}"])
        self._check_restored(ORIGINAL)

    def test_apply_again_after_restore(self) -> None:
        """還原後再還原會略過；再次套用重新記錄當時的值。"""
        self._run("apply", "成功", APPLY_DONE)
        self._run("restore", "成功", RESTORE_DONE)
        self._write_target(CHANGED)
        # 設為 restored 之後中斷時會留下的內容，都不能再使用
        self.record.write_bytes(b"{}")
        write_value(self.item_key, "Installed", ["stale"], REG_MULTI_SZ)

        self.assertEqual(self._run("restore", "略過", ALREADY_RESTORED), [f"略過：{ALREADY_RESTORED}"])
        self._check_target(CHANGED)

        lines = self._run("apply", "成功", APPLY_DONE)
        self.assertEqual(
            lines,
            ["installed=[]", "prepare", "apply original=8 prepared=ready", "installed=[demo]", f"成功：{APPLY_DONE}"],
        )
        self._check_target(APPLIED)
        self._check_state("applied", ["demo"])
        self._check_record(CHANGED)

        self._run("restore", "成功", RESTORE_DONE)
        self._check_restored(CHANGED)

    def test_already_applied(self) -> None:
        """原本就是預期狀態：略過，但仍記錄原值；還原後保持原樣。"""
        # Added 原本就存在，所以不使用 _check_record
        self._write_target(APPLIED)
        lines = self._run("apply", "略過", APPLY_SKIPPED)
        self.assertEqual(lines, ["installed=[]", f"略過：{APPLY_SKIPPED}"])
        self._check_state("applied", [])
        content = self.record.read_bytes()
        self.assertEqual(self._state("RecordSha256"), hashlib.sha256(content).hexdigest())
        original = json.loads(content.decode("utf-8"))["original"]
        self.assertEqual(
            {name: (value["exists"], value["data"]) for name, value in original.items()},
            {"number": (True, "1"), "lines": (True, ["one", "two"]), "added": (True, "yes")},
        )

        self._run("restore", "成功", RESTORE_DONE)
        self._check_restored(APPLIED)

    def test_interrupted_apply(self) -> None:
        """套用中途失敗後，可以還原，也可以再次套用完成。"""
        self._interrupt_apply()
        self._check_record(ORIGINAL)
        lines = self._run("restore", "成功", RESTORE_DONE)
        self.assertIn("restore default=False installed=[demo]", lines)
        self._check_restored(ORIGINAL)

        self._interrupt_apply()
        content = self._check_record(ORIGINAL)
        lines = self._run("apply", "成功", APPLY_DONE)
        self.assertIn("apply original=5 prepared=ready", lines)
        self._check_target(APPLIED)
        self._check_state("applied", ["demo"])
        self.assertEqual(self._check_record(ORIGINAL), content)

    def test_interrupted_restore(self) -> None:
        """還原中途失敗時保留狀態與記錄，可以再次還原。"""
        self._run("apply", "成功", APPLY_DONE)
        content = self._check_record(ORIGINAL)
        self._run("restore", "失敗", "還原中斷", mode="restore-fail", exit_code=8)
        self._check_target(APPLIED | {"Number": ORIGINAL["Number"]})
        self._check_state("applied", ["demo"])
        self.assertEqual(self._check_record(ORIGINAL), content)

        lines = self._run("restore", "成功", RESTORE_DONE)
        self.assertIn("restore default=False installed=[demo]", lines)
        self._check_restored(ORIGINAL)

    # ---- 記錄無效 ----

    def _delete_record(self) -> None:
        self.record.unlink()

    def _change_original(self) -> None:
        """內容仍是正確的格式，但雜湊不符。"""
        record = json.loads(self.record.read_bytes().decode("utf-8"))
        record["original"]["number"]["data"] = "6"
        self.record.write_bytes(json.dumps(record).encode())

    def _change_item(self) -> None:
        """雜湊相符，但屬於別的項目。"""
        record = json.loads(self.record.read_bytes().decode("utf-8"))
        record["item"] = "other"
        content = json.dumps(record).encode()
        self.record.write_bytes(content)
        write_value(self.item_key, "RecordSha256", hashlib.sha256(content).hexdigest(), REG_SZ)

    def _check_invalid_record(self, damage: Callable[[], None], interrupted: bool) -> None:
        """套用時警告且不重寫記錄；還原時用預設值並說明，仍移除登錄記下的軟體。"""
        if interrupted:
            self._interrupt_apply()
        else:
            self._run("apply", "成功", APPLY_DONE)
            write_value(self.target, "Number", 3, REG_DWORD)
        damage()
        content = self.record.read_bytes() if self.record.exists() else None
        digest = self._state("RecordSha256")

        lines = self._run("apply", "成功", APPLY_DONE)
        self.assertIn(APPLY_WARNING, lines)
        self.assertIn("apply original=none prepared=ready", lines)
        self._check_target(APPLIED)
        self._check_state("applied", ["demo"])
        self.assertEqual(self.record.read_bytes() if self.record.exists() else None, content)
        self.assertEqual(self._state("RecordSha256"), digest)
        self.assertFalse(self.pending.exists())

        lines = self._run("restore", "成功", RESTORE_DEFAULT)
        self.assertEqual(lines, [RESTORE_WARNING, "restore default=True installed=[demo]", f"成功：{RESTORE_DEFAULT}"])
        self._check_restored(DEFAULT)

    def test_applied_record_deleted(self) -> None:
        self._check_invalid_record(self._delete_record, interrupted=False)

    def test_applied_record_changed(self) -> None:
        self._check_invalid_record(self._change_original, interrupted=False)

    def test_applied_record_of_other_item(self) -> None:
        self._check_invalid_record(self._change_item, interrupted=False)

    def test_applying_record_deleted(self) -> None:
        self._check_invalid_record(self._delete_record, interrupted=True)

    def test_applying_record_changed(self) -> None:
        self._check_invalid_record(self._change_original, interrupted=True)

    def test_restore_without_default(self) -> None:
        """記錄遺失又沒有預設值時，在改動前以失敗停止，狀態不變。"""
        self._run("apply", "成功", APPLY_DONE)
        self._delete_record()
        reason = f"原值記錄遺失或損壞，而 {windows_support.PLATFORM} 的預設值尚未量測，沒有改動系統"
        for name, default in {"GetDefault 沒有輸出": True, "沒有提供 GetDefault": False}.items():
            with self.subTest(name):
                self._write_script(default)
                lines = self._run("restore", "失敗", reason, mode="no-default", exit_code=1)
                self.assertEqual(lines, [])
                self._check_target(APPLIED)
                self._check_state("applied", ["demo"])

    # ---- 登錄沒有狀態 ----

    def test_restore_record_without_status(self) -> None:
        """登錄沒有狀態但有記錄檔：不信任其餘的值，用預設值還原，也不移除軟體。"""
        self._run("apply", "成功", APPLY_DONE)
        delete_value(self.item_key, "Status")
        lines = self._run("restore", "成功", RESTORE_DEFAULT)
        self.assertEqual(lines, [RESTORE_WARNING, "restore default=True installed=[]", f"成功：{RESTORE_DEFAULT}"])
        self._check_restored(DEFAULT)

    def test_apply_record_without_registry(self) -> None:
        """登錄整個遺失但有記錄檔：套用時警告且不重寫記錄，之後的還原仍用預設值。"""
        self._run("apply", "成功", APPLY_DONE)
        content = self.record.read_bytes()
        delete_key(self.item_key)
        write_value(self.target, "Number", 3, REG_DWORD)

        lines = self._run("apply", "成功", APPLY_DONE)
        self.assertIn(APPLY_WARNING, lines)
        self.assertIn("apply original=none prepared=ready", lines)
        self._check_target(APPLIED)
        self._check_state("applied", ["demo"])
        self.assertEqual(self.record.read_bytes(), content)
        self.assertIsNone(self._state("RecordSha256"))

        lines = self._run("restore", "成功", RESTORE_DEFAULT)
        self.assertIn(RESTORE_WARNING, lines)
        self._check_restored(DEFAULT)

    # ---- .pending ----

    def test_pending_without_status(self) -> None:
        """設為 applying 之前中斷：視為從未套用，再次套用時重新記錄。"""
        self._run("apply", "成功", APPLY_DONE)
        self.record.rename(self.pending)
        delete_value(self.item_key, "Status")
        # 這時還沒有改動過系統；換成別的值，才能分辨是否重新記錄
        self._write_target(CHANGED)

        self.assertEqual(self._run("restore", "略過", NEVER_APPLIED), [f"略過：{NEVER_APPLIED}"])
        self._check_target(CHANGED)

        lines = self._run("apply", "成功", APPLY_DONE)
        self.assertIn("apply original=8 prepared=ready", lines)
        self.assertNotIn(APPLY_WARNING, lines)
        self._check_target(APPLIED)
        self._check_state("applied", ["demo"])
        self._check_record(CHANGED)

        self._run("restore", "成功", RESTORE_DONE)
        self._check_restored(CHANGED)

    def test_apply_with_pending_while_applying(self) -> None:
        """設為 applying 之後、改名之前中斷：套用時完成改名並沿用原值。"""
        self._interrupt_apply()
        content = self._check_record(ORIGINAL)
        self.record.rename(self.pending)

        lines = self._run("apply", "成功", APPLY_DONE)
        self.assertIn("apply original=5 prepared=ready", lines)
        self.assertNotIn(APPLY_WARNING, lines)
        self._check_target(APPLIED)
        self._check_state("applied", ["demo"])
        self.assertEqual(self._check_record(ORIGINAL), content)

    def test_restore_with_pending_while_applying(self) -> None:
        """同樣的中斷：還原時使用原值，不使用預設值。"""
        self._interrupt_apply()
        self.record.rename(self.pending)
        # 還原中途失敗，才看得到改名的結果
        self._run("restore", "失敗", "還原中斷", mode="restore-fail", exit_code=8)
        self._check_state("applying", ["demo"])
        self._check_record(ORIGINAL)

        self.record.rename(self.pending)
        lines = self._run("restore", "成功", RESTORE_DONE)
        self.assertEqual(lines, ["restore default=False installed=[demo]", f"成功：{RESTORE_DONE}"])
        self._check_restored(ORIGINAL)


class ScriptLocationTest(unittest.TestCase):
    def test_real_locations_are_replaced(self) -> None:
        """測試用腳本不含真正的狀態位置，不會改動執行測試的系統。"""
        real = [
            r"$ProvisionStateDirectory = '%ProgramData%\provision\state'",
            r"$ProvisionStateKey = 'HKLM\SOFTWARE\provision'",
        ]
        # common.ps1 的位置改變時，這個測試也要更新
        common = windows_scripts.common_text(support.REPO).splitlines()
        for line in real:
            self.assertEqual(common.count(line), 1, line)

        variables = {
            windows_support.STATE_DIRECTORY: r"C:\Temp\test\provision\state",
            windows_support.STATE_KEY: r"HKCU\Software\test\state",
            windows_support.SYSTEM_KEY: r"HKCU\Software\system",
        }
        for default in (True, False):
            with self.subTest(default=default):
                text = demo_script(r"HKCU\Software\target", variables, default)
                code = [line for line in text.splitlines() if not line.startswith("#")]
                for name in (windows_support.STATE_DIRECTORY, windows_support.STATE_KEY):
                    self.assertEqual(
                        [line for line in code if line.startswith(f"${name} =")], [f"${name} = '{variables[name]}'"]
                    )
                joined = "\n".join(code).lower()
                self.assertNotIn(r"%programdata%\provision", joined)
                self.assertNotIn(r"hklm\software\provision", joined)
                # 示範項目只操作測試機碼
                self.assertIn(r"$Key = 'HKCU\Software\target'", code)
                self.assertNotIn("HKLM", BODY + GET_DEFAULT)
                self.assertNotRegex(text, "@(KEY|PLATFORM)@")


if __name__ == "__main__":
    unittest.main()
