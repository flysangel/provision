# 註冊之後才建立的 bob 第一次登入：三項都已套用（US2-1、US2-3）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$user = 'bob'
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

# 案例自己的元件：之後的登入由它寫入的值得知 Active Setup 已執行，才能判定「沒有套用」
$key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Active Setup\Installed Components\{FFFFFFFF-7007-4007-8007-000000000019}'
$stub = "$([Environment]::SystemDirectory)\reg.exe add HKCU\Software\provision-case /v Done /t REG_DWORD /d 1 /f"
[Microsoft.Win32.Registry]::SetValue($key, '', 'provision case', 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'StubPath', $stub, 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'Version', '1', 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'IsInstalled', 1, 'DWord')
exit 0
