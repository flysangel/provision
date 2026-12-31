# alice 改掉一項後再次登入：修改仍在，其他兩項不變（US2-2、SC-002）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$user = 'alice'
$sid = (Get-LocalUser -Name $user -ErrorAction Stop).SID.Value
$advanced = "HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"

function Wait-Until {
    param([int]$Seconds, [scriptblock]$Test)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $found = & $Test
        if ($found -or $watch.Elapsed.TotalSeconds -ge $Seconds) { return $found }
        Start-Sleep -Seconds 2
    }
}

function Test-Desktop {
    foreach ($desktop in @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop)) {
        $owner = Invoke-CimMethod -InputObject $desktop -MethodName 'GetOwnerSid' -ErrorAction SilentlyContinue
        if ($null -ne $owner -and $owner.ReturnValue -eq 0 -and $owner.Sid -eq $sid) { return $true }
    }
    return $false
}

# 不存在的值是空字串；GetValue 讀完就關閉機碼，不影響登出
function Get-UserSetting {
    return @('LaunchTo', 'HideFileExt', 'ExtendedUIHoverTime' | ForEach-Object {
            [string][Microsoft.Win32.Registry]::GetValue($advanced, $_, '')
        }) -join ','
}

# 由 second 步驟註冊的元件寫入；alice 上次登入時還沒有它
function Test-ActiveSetup {
    return [string][Microsoft.Win32.Registry]::GetValue("HKEY_USERS\$sid\Software\provision-case", 'Done', '') -eq '1'
}

if (-not (Wait-Until 180 { Test-Desktop })) { throw "$user 的桌面沒有出現" }
if (-not (Wait-Until 180 { Test-ActiveSetup })) { throw "$user 再次登入後 Active Setup 沒有執行" }
# 元件的執行順序沒有文件保證，再等一段時間
Start-Sleep -Seconds 15
$now = Get-UserSetting
if ($now -ne '1,1,2147483647') { throw "$user 再次登入後的設定應該是 1,1,2147483647，實際是 $now" }
exit 0
