# 帶入的密碼等於公開預設值，bigred 以遠端桌面登入：這次登入必須出現提醒（US1-8）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$user = 'bigred'
$sid = (Get-LocalUser -Name $user -ErrorAction Stop).SID.Value

function Wait-Until {
    param([int]$Seconds, [scriptblock]$Test)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $found = & $Test
        if ($found -or $watch.Elapsed.TotalSeconds -ge $Seconds) { return $found }
        Start-Sleep -Seconds 2
    }
}

# 這次登入的開始時間：桌面所在工作階段的 winlogon 啟動時間；桌面還沒出現時不輸出
function Get-LogonStart {
    foreach ($desktop in @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop)) {
        $owner = Invoke-CimMethod -InputObject $desktop -MethodName 'GetOwnerSid' -ErrorAction SilentlyContinue
        if ($null -eq $owner -or $owner.ReturnValue -ne 0 -or $owner.Sid -ne $sid) { continue }
        $filter = "Name='winlogon.exe' AND SessionId=$($desktop.SessionId)"
        $logon = @(Get-CimInstance -ClassName Win32_Process -Filter $filter -ErrorAction Stop)
        if ($logon.Count -gt 0) { return $logon[0].CreationDate }
    }
}

# RemindedAt 只有真的顯示提醒時才更新；這個方法讀完就關閉機碼，不影響登出
function Test-Reminded {
    $value = [string][Microsoft.Win32.Registry]::GetValue("HKEY_USERS\$sid\Software\provision", 'RemindedAt', '')
    return $value -ne '' -and [long]$value -gt $start.ToUniversalTime().Ticks
}

$start = Wait-Until 180 { Get-LogonStart }
if (-not $start) { throw "$user 的桌面沒有出現" }
if (-not (Wait-Until 120 { Test-Reminded })) { throw "$user 登入後沒有出現提醒" }
exit 0
