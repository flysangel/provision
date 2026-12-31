# 仍是公開預設密碼時重跑：標明略過、仍然提醒、不重設密碼（FR-003、FR-004）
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
    param([string]$Action)
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts $Action 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "$Action 的結束碼是 ${LASTEXITCODE}：`n$output" }
    return $output
}

$before = (Get-LocalUser -Name 'bigred' -ErrorAction Stop).PasswordLastSet
$output = Invoke-Accounts 'apply'
if ($output -notmatch '(?m)^略過：' -or $output -match '(?m)^成功：') { throw "重跑沒有標明略過：`n$output" }
$notices = @($output -split "`n" | Where-Object { $_ -like '提醒：*' })
if ($notices.Count -ne 1 -or -not $output.TrimEnd().EndsWith($notice, [StringComparison]::Ordinal)) {
    throw "結尾應該恰有一行提醒：`n$output"
}
if ((Get-LocalUser -Name 'bigred' -ErrorAction Stop).PasswordLastSet -ne $before) { throw '重跑更動了密碼' }
exit 0
