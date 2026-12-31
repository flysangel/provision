"""windows/accounts.ps1：清單解析、密碼狀態的判斷順序、結尾與登入時的提醒（specs/007-windows-accounts-rdp）。

只載入腳本的函式，不執行套用或還原；讀取帳號、時間與驗證密碼的函式換成替身，紀錄寫在 HKCU 的測試機碼。
判斷順序的測試會改變機碼的權限，所以 Windows 上必須以系統管理員執行。真正的帳號由 VM 實測。
"""

import json
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests import support, windows_support
from tools import windows_check, windows_scripts

SCRIPT = windows_scripts.script_path("accounts")
VERIFY = windows_scripts.verify_path("accounts")
# 這一行起是執行的部分
ITEM_START = "\ntry {\n    Invoke-ProvisionItem "
PASSWORD_KEY = "AccountsPasswordKey"
DIRECTORY = "AccountsDirectory"
SID = "S-1-5-21-1-2-3-1001"
SECRET = "Never-Print-This-1"
REMINDER = "提醒：帳號 bigred 使用公開的預設密碼，請立即更改"


def read(path: str) -> str:
    return (support.REPO / path).read_bytes().decode()


def functions(variables: dict[str, str] | None = None) -> str:
    """accounts.ps1 執行部分之前的內容，兩個內嵌區段都寫入 repo 目前的原稿。"""
    head, separator, _ = read(SCRIPT).partition(ITEM_START)
    if not separator:
        raise AssertionError("找不到 accounts.ps1 執行的部分")
    text = windows_support.embed_common(head + "\n")
    begin, end = f"\n{windows_scripts.REMOTE_DESKTOP_BEGIN}\n", f"{windows_scripts.REMOTE_DESKTOP_END}\n"
    before, rest = text.split(begin, 1)
    library = windows_scripts.remote_desktop_text(support.REPO)
    text = before + begin + library + end + rest.split(end, 1)[1]
    return windows_support.replace_variables(text, variables or {})


def here_string(name: str) -> str:
    match = re.search(rf"^\${name} = @'\n(.*?)\n'@$", read(SCRIPT), re.MULTILINE | re.DOTALL)
    if not match:
        raise AssertionError(f"找不到 ${name}")
    return match[1]


class TextTest(unittest.TestCase):
    """不需要 PowerShell 的檢查。"""

    def test_format(self) -> None:
        files = [SCRIPT, VERIFY]
        self.assertEqual(windows_check._encoding(support.REPO, files), [])
        problems = windows_scripts.scan(support.REPO)[1] + windows_check._forbidden(support.REPO, files)
        self.assertEqual([problem for problem in problems if problem.file in files], [])

    def test_markers(self) -> None:
        text = read(SCRIPT)
        self.assertIn(f"\n{windows_scripts.COMMON_END}\n{windows_scripts.REMOTE_DESKTOP_BEGIN}\n", text)
        self.assertIsNotNone(windows_scripts.common_section(text))
        self.assertIsNotNone(windows_scripts.remote_desktop_section(text))

    def test_command_program_is_ascii(self) -> None:
        match = re.search(r"^\$AccountsReminderCommand = @\(\n(.*?)^\) -join \"`r`n\"$", read(SCRIPT), re.M | re.S)
        self.assertIsNotNone(match)
        self.assertTrue(match[1].isascii(), match[1])
        self.assertIn("-Terminal", match[1])

    def test_reminder_text(self) -> None:
        source = here_string("AccountsReminderSource")
        self.assertIn("public default password", source)
        self.assertIn("使用公開的預設密碼", source)
        self.assertTrue(source.rstrip().endswith("exit 0"))
        self.assertIn("提醒：帳號 $($user.Name) 使用公開的預設密碼，請立即更改", read(SCRIPT))

    def test_native_code_has_no_single_quote(self) -> None:
        """它會放入小程式的單引號字串。"""
        self.assertNotIn("'", here_string("AccountsNative"))

    def test_password_is_not_in_a_command_line(self) -> None:
        for number, line in enumerate(read(SCRIPT).splitlines(), 1):
            if re.search(r"Invoke-Provision(?:Command|Script)|ProcessStartInfo|Start-Process|<Arguments>", line):
                self.assertNotRegex(line, r"(?i)\$\S*password", f"第 {number} 行")

    def test_verify_outputs_no_sensitive_value(self) -> None:
        text = read(VERIFY)
        for word in ("PasswordLastSet", "'Checked'", "SessionId"):
            self.assertNotIn(word, text)


@windows_support.powershell_only
class AccountsTest(unittest.TestCase):
    def setUp(self) -> None:
        self.directory = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()

    def _run(
        self,
        body: str,
        *,
        env: dict[str, str] | None = None,
        variables: dict[str, str] | None = None,
        action: str = "apply",
    ) -> subprocess.CompletedProcess:
        file = self.directory / "accounts.ps1"
        file.write_bytes((functions(variables) + body).encode())
        return windows_support.run_script(file, [action], server=None, env=env)

    def _detail(self, process: subprocess.CompletedProcess) -> str:
        return f"結束碼：{process.returncode}\nstdout:\n{process.stdout}\nstderr:\n{process.stderr}"


GROUPS = r"""
function Get-AccountsLocalGroup {
    [pscustomobject]@{ Name = 'Administrators'; Sid = 'S-1-5-32-544' }
    [pscustomobject]@{ Name = 'Users'; Sid = 'S-1-5-32-545' }
    [pscustomobject]@{ Name = 'Remote Desktop Users'; Sid = 'S-1-5-32-555' }
}
"""


class ListTest(AccountsTest):
    BODY = (
        GROUPS
        + r"""
Invoke-ProvisionMain {
    $parsed = @(ConvertFrom-AccountsList ([string]$env:PROVISION_ACCOUNTS))
    $passwords = Get-AccountsSuppliedPassword @($parsed | ForEach-Object { $_.Name })
    foreach ($account in @(Resolve-AccountsList $parsed)) {
        Write-ProvisionLine "$($account.Name)=$($account.Groups -join ',') $($passwords.ContainsKey($account.Name))"
    }
}
"""
    )

    def _list(self, value: object, env: dict[str, str] | None = None) -> subprocess.CompletedProcess:
        text = value if isinstance(value, str) else json.dumps(value)
        return self._run(self.BODY, env={"PROVISION_ACCOUNTS": text} | (env or {}))

    def _check(self, value: object, lines: list[str], env: dict[str, str] | None = None) -> None:
        process = self._list(value, env)
        self.assertEqual(process.returncode, 0, self._detail(process))
        self.assertEqual(process.stdout.splitlines(), lines, self._detail(process))
        self.assertNotIn(SECRET, process.stdout + process.stderr)

    def test_default(self) -> None:
        self._check("", ["bigred=S-1-5-32-544,S-1-5-32-555 False"])

    def test_names_and_sids(self) -> None:
        """群組可用名稱或 SID；Remote Desktop Users 一律加入且不重複；密碼的變數不分大小寫。"""
        value = [
            {"name": "alice", "groups": ["administrators"]},
            {"name": "bob.b", "groups": []},
            {"name": "carol", "groups": ["S-1-5-32-555", "S-1-5-32-545"]},
        ]
        lines = [
            "alice=S-1-5-32-544,S-1-5-32-555 True",
            "bob.b=S-1-5-32-555 False",
            "carol=S-1-5-32-555,S-1-5-32-545 False",
        ]
        self._check(value, lines, {"PROVISION_ALICE_PASSWORD": SECRET})

    def test_single_account(self) -> None:
        self._check([{"name": "alice", "groups": []}], ["alice=S-1-5-32-555 False"])

    def test_errors(self) -> None:
        good = {"name": "alice", "groups": []}
        cases: list[tuple[object, str]] = [
            ("{", "JSON"),
            (f'[{{"name": "alice", "password": {SECRET}}}]', "JSON"),
            ("[]", "1 到 50"),
            (good, "1 到 50"),
            ([good | {"name": f"user{number}"} for number in range(51)], "1 到 50"),
            ([good, "bob"], "第 2 筆"),
            ([good | {"password": SECRET}], "password"),
            ([{"name": "alice"}], "缺少 groups"),
            ([{"groups": []}], "缺少 name"),
            ([good | {"groups": "Users"}], "groups 必須是陣列"),
            ([good | {"groups": [1]}], "groups 必須是群組名稱"),
            ([good | {"groups": ["no-such-group"]}], "第 1 筆的群組不存在"),
            ([good | {"groups": ["Users", "S-1-5-32-545"]}], "群組重複"),
            ([good, good | {"name": "ALICE"}], "第 2 筆的 name 重複"),
            ([good | {"name": "users"}], "本機群組同名"),
        ]
        cases += [([good | {"name": name}], "name 不正確") for name in ("", "-a", "a b", "a.", "a" * 21, 5)]
        for value, message in cases:
            with self.subTest(value=str(value)[:60]):
                process = self._list(value)
                self.assertEqual(process.returncode, 2, self._detail(process))
                self.assertIn(message, process.stderr)
                self.assertEqual(process.stdout, "")
                self.assertNotIn(SECRET, process.stderr)

    def test_password_variables(self) -> None:
        for name, value, message in (
            ("PROVISION_BIGREAD_PASSWORD", SECRET, "不在清單內"),
            ("PROVISION_BIGRED_PASSWORD", "", "是空的"),
        ):
            with self.subTest(name):
                process = self._list("", {name: value})
                self.assertEqual(process.returncode, 2, self._detail(process))
                self.assertIn(message, process.stderr)
                self.assertIn(name, process.stderr)
                self.assertNotIn(SECRET, process.stdout + process.stderr)


class PolicyTest(AccountsTest):
    def test_problems(self) -> None:
        cases = [
            ("bigred", "Provision-2026", 14, "True", True),
            ("bigred", "Provision-2026", 15, "True", False),
            ("bigred", "aaaa", 0, "", True),
            ("bigred", "aaaaaaaa1", 0, "True", False),
            ("Provision", "Provision-2026", 0, "True", False),
            ("Provision", "Provision-2026", 0, "", True),
            ("pr", "Provision-2026", 0, "True", True),
        ]
        body = "\nInvoke-ProvisionMain {\n"
        for name, password, length, complexity, _ in cases:
            policy = f"([pscustomobject]@{{ MinimumLength = {length}; Complexity = [bool]'{complexity}' }})"
            body += f"    $problem = Get-AccountsPasswordProblem '{name}' '{password}' {policy}\n"
            body += "    Write-ProvisionLine ([string]($problem -eq ''))\n"
        process = self._run(body + "}\n")
        self.assertEqual(process.returncode, 0, self._detail(process))
        self.assertEqual(process.stdout.splitlines(), [str(case[-1]) for case in cases])


class PasswordStateTest(AccountsTest):
    """每個案例判斷兩次；calls 是以公開預設值驗證的總次數。"""

    BODY = r"""
$Calls = 0
function Get-AccountsPasswordTime { param([string]$Sid) return '200' }
function Get-AccountsLockoutThreshold { return [int]$env:TEST_THRESHOLD }
function Test-AccountsDefaultPassword {
    param([string]$Name)
    $script:Calls++
    return [int]$env:TEST_RESULT
}
function Get-AccountsUserRecord {
    param([string]$Sid)
    if (-not $env:TEST_OWN) { return $null }
    $parts = $env:TEST_OWN.Split(':')
    return [pscustomobject]@{ Checked = $parts[0]; IsDefault = $parts[1] -eq '1' }
}
Invoke-ProvisionMain {
    if ($env:TEST_RECORD) {
        $parts = $env:TEST_RECORD.Split(':')
        Set-AccountsRecord '@SID@' $parts[0] ($parts[1] -eq '1')
    }
    $first = Resolve-AccountsPassword '@SID@' 'bigred'
    $second = Resolve-AccountsPassword '@SID@' 'bigred'
    $record = Get-AccountsRecord '@SID@'
    Write-ProvisionLine "$first $second calls=$script:Calls record=$($record.Checked):$([int]$record.IsDefault)"
}
""".replace("@SID@", SID)

    def test_order(self) -> None:
        # 名稱、機器層級、使用者層級、鎖定門檻、驗證結果、預期輸出
        cases = [
            ("機器層級相符", "200:1", "200:0", 0, 0, "True True calls=0 record=200:1"),
            ("機器層級相符且不是預設值", "200:0", "200:1", 0, 1, "False False calls=0 record=200:0"),
            ("使用者層級相符", "100:0", "200:1", 0, 0, "True True calls=0 record=200:1"),
            ("門檻太低", "100:1", "100:1", 3, 1, "False False calls=0 record=100:1"),
            ("讀不到門檻且沒有紀錄", "", "", -1, 1, "False False calls=0 record=:0"),
            ("驗證相同", "100:0", "100:0", 5, 1, "True True calls=1 record=200:1"),
            ("驗證不同", "100:1", "", 0, 0, "False False calls=1 record=200:0"),
            ("門檻 10 且沒有紀錄", "", "", 10, 0, "False False calls=1 record=200:0"),
        ]
        for label, record, own, threshold, result, expected in cases:
            with self.subTest(label), windows_support.temporary_key() as key:
                process = self._run(
                    self.BODY,
                    variables={PASSWORD_KEY: rf"{key}\provision-password"},
                    env={
                        "TEST_RECORD": record,
                        "TEST_OWN": own,
                        "TEST_THRESHOLD": str(threshold),
                        "TEST_RESULT": str(result),
                    },
                )
                self.assertEqual(process.returncode, 0, self._detail(process))
                self.assertEqual(process.stdout.splitlines(), [expected], self._detail(process))


class NoticeTest(AccountsTest):
    """流程以 exit 結束後仍印出提醒，而且是最後的內容。"""

    BODY = r"""
function Test-ProvisionAdministrator { return $true }
function Get-AccountsUser {
    [pscustomobject]@{ Name = 'bigred'; SID = [pscustomobject]@{ Value = '@SID@' } }
    [pscustomobject]@{ Name = 'other'; SID = [pscustomobject]@{ Value = '@SID@2' } }
}
function Resolve-AccountsPassword { param([string]$Sid, [string]$Name) return $true }
try {
    Invoke-ProvisionMain {
        (Open-ProvisionKey "$script:AccountsPasswordKey\@SID@" -Create).Dispose()
        if ($env:TEST_FAIL) { Stop-Provision 7 '示範的失敗' }
        Complete-ProvisionItem '略過' '已經是預期狀態'
    }
} finally {
    Write-AccountsNotice
}
""".replace("@SID@", SID)

    def setUp(self) -> None:
        super().setUp()
        key = self.enterContext(windows_support.temporary_key())
        self.variables = {PASSWORD_KEY: rf"{key}\provision-password"}

    def test_skipped(self) -> None:
        process = self._run(self.BODY, variables=self.variables)
        self.assertEqual(process.returncode, 0, self._detail(process))
        self.assertEqual(process.stdout.splitlines(), ["略過：已經是預期狀態", REMINDER], self._detail(process))

    def test_failed(self) -> None:
        process = self._run(self.BODY, variables=self.variables, env={"TEST_FAIL": "1"})
        self.assertEqual(process.returncode, 7, self._detail(process))
        self.assertEqual(process.stdout.splitlines(), [REMINDER], self._detail(process))
        self.assertEqual(process.stderr.splitlines(), ["錯誤：示範的失敗"], self._detail(process))

    def test_notice_file(self) -> None:
        """附加到檔案，不印出。"""
        file = self.directory / "notice.txt"
        file.write_bytes("先前的提醒\n".encode())
        env = {"PROVISION_NOTICE_FILE": str(file), "TEST_FAIL": "1"}
        process = self._run(self.BODY, variables=self.variables, env=env)
        self.assertEqual(process.returncode, 7, self._detail(process))
        self.assertEqual(process.stdout, "", self._detail(process))
        self.assertEqual(file.read_bytes().decode().splitlines(), ["先前的提醒", REMINDER])

    def test_restore(self) -> None:
        process = self._run(self.BODY, variables=self.variables, action="restore")
        self.assertEqual(process.returncode, 0, self._detail(process))
        self.assertEqual(process.stdout.splitlines(), ["略過：已經是預期狀態"], self._detail(process))


class AutoRunTest(AccountsTest):
    BODY = r"""
Invoke-ProvisionMain {
    $joined = Join-AccountsAutoRun 'echo original'
    if ((Join-AccountsAutoRun $joined) -cne $joined) { throw '重複加入' }
    if ((Join-AccountsAutoRun '') -cne (Get-AccountsAutoRunPrefix)) { throw '沒有原有內容時不正確' }
    Write-ProvisionLine $joined
}
"""

    def test_autorun(self) -> None:
        """以 cmd.exe 執行加入後的內容；目錄含空格。"""
        directory = self.directory / "with space"
        directory.mkdir()
        (directory / "password-reminder.cmd").write_bytes(b"@echo reminded\r\n@exit /b 0\r\n")
        process = self._run(self.BODY, variables={DIRECTORY: str(directory)})
        self.assertEqual(process.returncode, 0, self._detail(process))
        batch = self.directory / "autorun.cmd"
        # 同一個行程執行兩次，第二次相當於之後再啟動的 cmd.exe
        line = process.stdout.strip()
        batch.write_bytes(f"@echo off\r\n{line}\r\n{line}\r\n".encode())
        for environment, expected in (
            ("set SSH_TTY=", ["original", "original"]),
            ("set SSH_TTY=windows-pty", ["reminded", "original", "original"]),
        ):
            with self.subTest(environment):
                start = self.directory / "start.cmd"
                start.write_bytes(f'@{environment}\r\n@call "{batch}"\r\n'.encode())
                result = subprocess.run(["cmd.exe", "/d", "/c", str(start)], capture_output=True, text=True, timeout=60)
                self.assertEqual(result.stdout.split(), expected, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
