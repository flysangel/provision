# 在 alice 登入中還原：三個元件與小程式都移除，alice 的值不變；之後建立新使用者 carol（US2-5）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$sid = (Get-LocalUser -Name 'alice' -ErrorAction Stop).SID.Value
$advanced = "HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"

function Invoke-Script {
    param([string]$Name, [string]$Action)
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $Name) $Action 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    $code = $LASTEXITCODE
    if ($output.Contains($password)) { throw '輸出含有密碼' }
    if ($code -ne 0) { throw "$Name $Action 的結束碼是 ${code}：`n$output" }
    if ($output -notmatch '(?m)^成功：') { throw "$Name $Action 沒有回報成功：`n$output" }
}

# 不存在的值是空字串；GetValue 讀完就關閉機碼，不影響登出
function Get-UserSetting {
    return @('LaunchTo', 'HideFileExt', 'ExtendedUIHoverTime' | ForEach-Object {
            [string][Microsoft.Win32.Registry]::GetValue($advanced, $_, '')
        }) -join ','
}

Invoke-Script 'logon-settings.ps1' 'restore'
$now = Get-UserSetting
if ($now -ne '1,1,2147483647') { throw "還原改動了 alice 的設定，實際是 $now" }

$components = 'HKLM:\SOFTWARE\Microsoft\Active Setup\Installed Components'
foreach ($id in '{2FDCCDF9-C0F4-43A9-808F-C789B0DAC471}', '{6EE02589-2DEB-44FE-9DF2-169A690C449C}', '{026A6294-EE25-4469-A680-CAAC0267C582}') {
    if (Test-Path -LiteralPath "$components\$id") { throw "還原後元件 $id 仍存在" }
}
$program = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\logon-settings.ps1'
if (Test-Path -LiteralPath $program) { throw '還原後小程式仍存在' }

$env:PROVISION_ACCOUNTS = '[{"name": "carol", "groups": []}]'
$env:PROVISION_CAROL_PASSWORD = $password
try {
    Invoke-Script 'accounts.ps1' 'apply'
} finally {
    Remove-Item -LiteralPath 'Env:PROVISION_ACCOUNTS', 'Env:PROVISION_CAROL_PASSWORD'
}
exit 0
