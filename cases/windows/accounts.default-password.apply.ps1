# 沒有清單也沒有密碼：只建立管理帳號 bigred，結尾提醒它使用公開預設密碼（US1-1、US1-4）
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

function Test-Member {
    param([string]$Group, [string]$Sid)
    return @(Get-LocalGroupMember -SID $Group -ErrorAction Stop | ForEach-Object { $_.SID.Value }) -contains $Sid
}

$before = @(Get-LocalUser | ForEach-Object { $_.Name })
$output = Invoke-Accounts 'apply'
if ($output -notmatch '(?m)^成功：') { throw "沒有回報成功：`n$output" }
$notices = @($output -split "`n" | Where-Object { $_ -like '提醒：*' })
if ($notices.Count -ne 1 -or -not $output.TrimEnd().EndsWith($notice, [StringComparison]::Ordinal)) {
    throw "結尾應該恰有一行提醒：`n$output"
}

$created = @(Get-LocalUser | ForEach-Object { $_.Name } | Where-Object { $before -notcontains $_ })
if (($created -join ',') -ne 'bigred') { throw "應該只建立 bigred，實際建立：$($created -join '、')" }
$user = Get-LocalUser -Name 'bigred' -ErrorAction Stop
if (-not $user.Enabled) { throw 'bigred 沒有啟用' }
foreach ($group in 'S-1-5-32-544', 'S-1-5-32-555') {
    if (-not (Test-Member $group $user.SID.Value)) { throw "bigred 不在群組 $group" }
}

# 供 quiet 步驟確認登入後提醒的工作執行完；這個記錄預設關閉
$log = New-Object System.Diagnostics.Eventing.Reader.EventLogConfiguration 'Microsoft-Windows-TaskScheduler/Operational'
try {
    $log.IsEnabled = $true
    $log.SaveChanges()
} finally {
    $log.Dispose()
}
exit 0
