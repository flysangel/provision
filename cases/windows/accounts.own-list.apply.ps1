# 自己的清單：alice 是管理員並使用公開預設密碼，bob 沒有指定群組並帶入密碼；只提醒 alice（US1-3、US1-4、US1-11）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$notice = '提醒：帳號 alice 使用公開的預設密碼，請立即更改'

function Invoke-Accounts {
    param([string]$Action)
    $ErrorActionPreference = 'Continue'
    $env:PROVISION_ACCOUNTS = '[{"name": "alice", "groups": ["S-1-5-32-544"]}, {"name": "bob", "groups": []}]'
    $env:PROVISION_BOB_PASSWORD = $password
    try {
        $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts $Action 2>&1 |
                ForEach-Object { [string]$_ }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        Remove-Item -LiteralPath 'Env:PROVISION_ACCOUNTS', 'Env:PROVISION_BOB_PASSWORD'
    }
    if ($output.Contains($password)) { throw '輸出含有密碼' }
    if ($code -ne 0) { throw "$Action 的結束碼是 ${code}：`n$output" }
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
    throw "結尾應該只提醒 alice：`n$output"
}

# 恰好是這兩個，所以也沒有 bigred、rbean 與 gbean
$created = @(Get-LocalUser | ForEach-Object { $_.Name } | Where-Object { $before -notcontains $_ } | Sort-Object)
if (($created -join ',') -ne 'alice,bob') { throw "應該只建立 alice 與 bob，實際建立：$($created -join '、')" }
$alice = (Get-LocalUser -Name 'alice' -ErrorAction Stop).SID.Value
$bob = (Get-LocalUser -Name 'bob' -ErrorAction Stop).SID.Value
if (-not (Test-Member 'S-1-5-32-544' $alice)) { throw 'alice 不在 Administrators' }
if (Test-Member 'S-1-5-32-544' $bob) { throw 'bob 不應該在 Administrators' }
foreach ($sid in $alice, $bob) {
    if (-not (Test-Member 'S-1-5-32-555' $sid)) { throw "$sid 不在 Remote Desktop Users" }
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
