# 帳號已存在時帶入另一個密碼：更新密碼並停止提醒（US1-10）。下一步以新密碼登入
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Accounts {
    param([string]$Action, [string]$Secret)
    $ErrorActionPreference = 'Continue'
    $env:PROVISION_BIGRED_PASSWORD = $Secret
    try {
        $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts $Action 2>&1 |
                ForEach-Object { [string]$_ }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        Remove-Item -LiteralPath 'Env:PROVISION_BIGRED_PASSWORD'
    }
    if ($output.Contains($password)) { throw '輸出含有密碼' }
    if ($code -ne 0) { throw "$Action 的結束碼是 ${code}：`n$output" }
    return $output
}

$before = Get-LocalUser -Name 'bigred' -ErrorAction Stop
$output = Invoke-Accounts 'apply' $password
if ($output -notmatch '(?m)^成功：') { throw "沒有回報成功：`n$output" }
if ($output -match '(?m)^提醒：') { throw "帶入非預設的密碼時不應該提醒：`n$output" }
$after = Get-LocalUser -Name 'bigred' -ErrorAction Stop
if ($after.SID.Value -ne $before.SID.Value) { throw 'bigred 被重新建立' }
if ($after.PasswordLastSet -eq $before.PasswordLastSet) { throw '密碼沒有更新' }
exit 0
