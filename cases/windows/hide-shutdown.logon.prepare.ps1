# 以 SYSTEM 建立 alice 並套用；下一步以遠端桌面登入（US4-1）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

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

$env:PROVISION_ACCOUNTS = '[{"name": "alice", "groups": []}]'
$env:PROVISION_ALICE_PASSWORD = $password
try {
    Invoke-Script 'accounts.ps1' 'apply'
} finally {
    Remove-Item -LiteralPath 'Env:PROVISION_ACCOUNTS', 'Env:PROVISION_ALICE_PASSWORD'
}
Invoke-Script 'hide-shutdown.ps1' 'apply'
exit 0
