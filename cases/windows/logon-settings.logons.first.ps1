# alice 第一次登入：三項都已套用。之後把副檔名改回隱藏，當作使用者自己的修改（US2-1）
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

if (-not (Wait-Until 180 { Test-Desktop })) { throw "$user 的桌面沒有出現" }
if (-not (Wait-Until 180 { (Get-UserSetting) -eq '1,0,2147483647' })) {
    throw "$user 第一次登入後沒有套用全部設定，實際是 $(Get-UserSetting)"
}

[Microsoft.Win32.Registry]::SetValue($advanced, 'HideFileExt', 1, 'DWord')
exit 0
