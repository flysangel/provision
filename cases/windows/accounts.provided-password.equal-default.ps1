# 帶入等於公開預設值的密碼：仍然提醒（US1-8）。下一步以公開預設值登入
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$notice = '提醒：帳號 bigred 使用公開的預設密碼，請立即更改'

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
    if ($code -ne 0) { throw "$Action 的結束碼是 ${code}：`n$output" }
    return $output
}

$output = Invoke-Accounts 'apply' 'Provision-2026'
if ($output -notmatch '(?m)^成功：') { throw "沒有回報成功：`n$output" }
$notices = @($output -split "`n" | Where-Object { $_ -like '提醒：*' })
if ($notices.Count -ne 1 -or -not $output.TrimEnd().EndsWith($notice, [StringComparison]::Ordinal)) {
    throw "結尾應該恰有一行提醒：`n$output"
}
exit 0
