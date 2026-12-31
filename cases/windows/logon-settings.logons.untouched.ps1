# 還原後才登入的 carol 沒有套用任何一項；已登出的 alice 與 bob 的值不變（US2-5、SC-002）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$user = 'carol'
$sid = (Get-LocalUser -Name $user -ErrorAction Stop).SID.Value
$reg = Join-Path ([Environment]::SystemDirectory) 'reg.exe'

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

# Hive 是 HKEY_USERS 下的名稱。不存在的值是空字串；GetValue 讀完就關閉機碼，不影響登出與卸載
function Get-UserSetting {
    param([string]$Hive)
    $advanced = "HKEY_USERS\$Hive\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
    return @('LaunchTo', 'HideFileExt', 'ExtendedUIHoverTime' | ForEach-Object {
            [string][Microsoft.Win32.Registry]::GetValue($advanced, $_, '')
        }) -join ','
}

# 由 second 步驟註冊的元件寫入
function Test-ActiveSetup {
    return [string][Microsoft.Win32.Registry]::GetValue("HKEY_USERS\$sid\Software\provision-case", 'Done', '') -eq '1'
}

# 已登出的使用者：暫時載入他的登錄檔；Windows 還沒有卸載時直接讀取
function Get-SavedSetting {
    param([string]$Name)
    $saved = (Get-LocalUser -Name $Name -ErrorAction Stop).SID.Value
    if ([Microsoft.Win32.Registry]::Users.GetSubKeyNames() -contains $saved) { return Get-UserSetting $saved }
    $list = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
    $directory = [string][Microsoft.Win32.Registry]::GetValue("$list\$saved", 'ProfileImagePath', '')
    if (-not $directory) { throw "找不到 $Name 的使用者設定檔" }
    $hive = "provision-case-$Name"
    $null = & $reg load "HKU\$hive" "$directory\NTUSER.DAT"
    if ($LASTEXITCODE -ne 0) { throw "無法載入 $Name 的登錄檔，結束碼是 $LASTEXITCODE" }
    try {
        return Get-UserSetting $hive
    } finally {
        $null = & $reg unload "HKU\$hive"
        if ($LASTEXITCODE -ne 0) { throw "無法卸載 $Name 的登錄檔，結束碼是 $LASTEXITCODE" }
    }
}

if (-not (Wait-Until 180 { Test-Desktop })) { throw "$user 的桌面沒有出現" }
if (-not (Wait-Until 180 { Test-ActiveSetup })) { throw "$user 登入後 Active Setup 沒有執行" }
# 元件的執行順序沒有文件保證，再等一段時間
Start-Sleep -Seconds 15

# 新使用者可能本來就有預設值，所以只要求不等於套用的值
$now = Get-UserSetting $sid
$values = $now.Split(',')
if ($values[0] -eq '1' -or $values[1] -eq '0' -or $values[2] -eq '2147483647') {
    throw "還原後 $user 不應該套用任何一項，實際是 $now"
}

$expected = @{ alice = '1,1,2147483647'; bob = '1,0,2147483647' }
foreach ($name in 'alice', 'bob') {
    $now = Get-SavedSetting $name
    if ($now -ne $expected[$name]) { throw "還原後 $name 的設定應該是 $($expected[$name])，實際是 $now" }
}
exit 0
