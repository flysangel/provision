# bigred 改掉密碼後以遠端桌面登入：提醒的工作執行完，但這次登入沒有出現提醒（US1-9、SC-004）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$user = 'bigred'
$task = 'provision-password-reminder'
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

# 由排程器的事件判斷：Windows 10 回報的上次執行時間可能比實際早 30 秒。
# 事件記錄由先前的步驟開啟；100 是開始，102 是執行完
function Test-TaskFinished {
    $query = "*[System[(EventID=100 or EventID=102) and TimeCreated[@SystemTime>='$($start.ToUniversalTime().ToString('o'))']] and " +
        "EventData[Data[@Name='TaskName']='\$task' and Data[@Name='UserContext']='$([Environment]::MachineName)\$user']]"
    $events = @(Get-WinEvent -LogName 'Microsoft-Windows-TaskScheduler/Operational' -FilterXPath $query -ErrorAction SilentlyContinue)
    $started = @($events | Where-Object { $_.Id -eq 100 })
    $finished = @($events | Where-Object { $_.Id -eq 102 })
    return $started.Count -gt 0 -and $finished.Count -ge $started.Count
}

$start = Wait-Until 180 { Get-LogonStart }
if (-not $start) { throw "$user 的桌面沒有出現" }
if (-not (Wait-Until 120 { Test-TaskFinished })) { throw "提醒的工作沒有在 $user 登入後執行完" }
# 一次登入可能觸發不只一次，等其他的執行也結束
Start-Sleep -Seconds 15
if (-not (Wait-Until 60 { Test-TaskFinished })) { throw '提醒的工作沒有結束' }

# RemindedAt 只有真的顯示提醒時才更新
$value = [string][Microsoft.Win32.Registry]::GetValue("HKEY_USERS\$sid\Software\provision", 'RemindedAt', '')
if ($value -ne '' -and [long]$value -gt $start.ToUniversalTime().Ticks) { throw "$user 登入後不應該出現提醒" }
exit 0
