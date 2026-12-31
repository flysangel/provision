# 重開機後，登錄與服務實際使用的授權設定都與帶入的相同；不帶設定重跑是略過，不改動也不提醒（US3-12、FR-019）。
# 只帶入多個工作階段的設定之後也執行一次，確認授權設定沒有被改動
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$script = Join-Path (Split-Path $PSScriptRoot) 'rds-host.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

# 依序排列並以逗號連接；清單可能是多個元素，也可能是一個以逗號分隔的字串
function Join-Server {
    param([object[]]$Values = @())
    return @(($Values -join ',').Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object) -join ','
}

function Assert-Licensing {
    $wanted = Join-Server @('license.example.invalid', '192.0.2.10')
    $key = Get-Item -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services' -ErrorAction Stop
    $names = @($key.GetValueNames())
    foreach ($name in 'LicensingMode', 'LicenseServers') {
        if ($names -notcontains $name) { throw "沒有政策值 $name" }
    }
    if ([string]$key.GetValueKind('LicensingMode') -ne 'DWord' -or $key.GetValue('LicensingMode') -ne 2) {
        throw "LicensingMode 不是 DWORD 2，實際是 $($key.GetValue('LicensingMode'))"
    }
    if ([string]$key.GetValueKind('LicenseServers') -ne 'String') { throw 'LicenseServers 不是 REG_SZ' }
    $servers = Join-Server @($key.GetValue('LicenseServers'))
    if ($servers -ne $wanted) { throw "LicenseServers 不符，實際是 $servers" }

    $setting = Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName 'Win32_TerminalServiceSetting' -ErrorAction Stop
    if ([string]$setting.LicensingType -ne '2') { throw "服務使用的授權模式應該是 2，實際是 $($setting.LicensingType)" }
    $result = Invoke-CimMethod -InputObject $setting -MethodName 'GetSpecifiedLicenseServerList' -ErrorAction Stop
    if ($result.ReturnValue -ne 0) { throw "無法讀取授權伺服器，代碼是 $($result.ReturnValue)" }
    $list = $result.PSObject.Properties['SpecifiedLSList']
    $servers = if ($null -eq $list) { '' } else { Join-Server @($list.Value) }
    if ($servers -ne $wanted) { throw "服務使用的授權伺服器不符，實際是 $servers" }
}

function Invoke-RdsHost {
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script apply 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "套用的結束碼是 ${LASTEXITCODE}：`n$output" }
    return $output
}

Assert-Licensing
$output = Invoke-RdsHost
if ($output -notmatch '(?m)^略過：') { throw "沒有帶入設定時應該是略過：`n$output" }
if ($output -match '(?m)^提醒：') { throw "已有授權伺服器，不應該提醒：`n$output" }
Assert-Licensing
exit 0
