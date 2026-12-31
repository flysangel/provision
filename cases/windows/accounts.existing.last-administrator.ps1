# dave 登出後：會失去最後一個可用的管理帳號時，還原以 1 停止；有其他管理帳號時才成功（US1-5、US1-6）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$administrators = 'S-1-5-32-544'
$remoteUsers = 'S-1-5-32-555'

function Invoke-Accounts {
    param([int]$Code, [string]$Action)
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts $Action 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne $Code) { throw "$Action 的結束碼應該是 $Code，實際是 ${LASTEXITCODE}：`n$output" }
    return $output
}

function Test-Member {
    param([string]$Group, [string]$Sid)
    return @(Get-LocalGroupMember -SID $Group -ErrorAction Stop | ForEach-Object { $_.SID.Value }) -contains $Sid
}

$carol = (Get-LocalUser -Name 'carol' -ErrorAction Stop).SID.Value
$dave = (Get-LocalUser -Name 'dave' -ErrorAction Stop).SID.Value

# 登出後設定檔可能較晚才卸載；仍載入時會因為另一個原因停止
$watch = [Diagnostics.Stopwatch]::StartNew()
while ([Microsoft.Win32.Registry]::Users.GetSubKeyNames() -contains $dave) {
    if ($watch.Elapsed.TotalSeconds -ge 120) { throw 'dave 登出後，使用者設定檔沒有卸載' }
    Start-Sleep -Seconds 2
}

# 還原會刪除 dave，並把 carol 移出 Administrators；這段期間停用其他管理帳號。代理程式是 SYSTEM，不受影響
$others = @(Get-LocalUser | Where-Object {
        $_.Enabled -and @($carol, $dave) -notcontains $_.SID.Value -and (Test-Member $administrators $_.SID.Value)
    })
if ($others.Count -eq 0) { throw '前置不符：沒有其他管理帳號' }
try {
    foreach ($user in $others) { Disable-LocalUser -SID $user.SID -ErrorAction Stop }
    $null = Invoke-Accounts 1 'restore'
} finally {
    foreach ($user in $others) { Enable-LocalUser -SID $user.SID -ErrorAction Stop }
}
foreach ($sid in $carol, $dave) {
    $null = Get-LocalUser -SID $sid -ErrorAction Stop
    foreach ($group in $administrators, $remoteUsers) {
        if (-not (Test-Member $group $sid)) { throw "停止之後 $sid 不在群組 $group" }
    }
}

$directory = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$dave").ProfileImagePath
if (-not [IO.File]::Exists("$directory\NTUSER.DAT")) { throw '前置不符：dave 沒有使用者設定檔' }
$output = Invoke-Accounts 0 'restore'
if ($output -notmatch '(?m)^成功：') { throw "沒有回報成功：`n$output" }
if ($output.IndexOf($directory, [StringComparison]::OrdinalIgnoreCase) -lt 0) { throw "沒有寫明 dave 的檔案在 ${directory}：`n$output" }
if (-not [IO.File]::Exists("$directory\NTUSER.DAT")) { throw 'dave 的檔案沒有保留' }

$sids = @(Get-LocalUser | ForEach-Object { $_.SID.Value })
if ($sids -contains $dave) { throw 'dave 沒有刪除' }
if ($sids -notcontains $carol) { throw '套用前就有的 carol 被刪除' }
if (-not (Get-LocalUser -SID $carol -ErrorAction Stop).Enabled) { throw 'carol 被停用' }
foreach ($group in $administrators, $remoteUsers) {
    if (Test-Member $group $carol) { throw "carol 仍在由本專案加入的群組 $group" }
}
if (-not (Test-Member 'S-1-5-32-545' $carol)) { throw 'carol 不在原本的 Users' }
exit 0
