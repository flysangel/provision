# 重開機後角色已生效，不帶設定重跑是略過但仍提醒；帶入授權設定後不再提醒，再以相同的值套用是略過（US3-12、US3-13）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$script = Join-Path (Split-Path $PSScriptRoot) 'rds-host.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$notice = '提醒：沒有設定 RDS 授權伺服器；需要 RDS CAL，寬限期是 120 天，到期後會拒絕連線'

function Invoke-RdsHost {
    param([string]$Expected, [hashtable]$Variables = @{})
    $ErrorActionPreference = 'Continue'
    foreach ($key in $Variables.Keys) { Set-Item -LiteralPath "Env:$key" -Value $Variables[$key] }
    try {
        $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script apply 2>&1 |
                ForEach-Object { [string]$_ }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        foreach ($key in $Variables.Keys) { Remove-Item -LiteralPath "Env:$key" }
    }
    if ($code -ne 0) { throw "套用的結束碼是 ${code}：`n$output" }
    if ($output -notmatch "(?m)^${Expected}：") { throw "結果應該是 ${Expected}：`n$output" }
    return $output
}

$feature = @(Get-WindowsFeature -Name 'RDS-RD-Server' -ErrorAction Stop)[0]
if ([string]$feature.InstallState -ne 'Installed') { throw "角色的狀態是 $($feature.InstallState)" }
$setting = Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName 'Win32_TerminalServiceSetting' -ErrorAction Stop
if ([string]$setting.TerminalServerMode -ne '1') { throw '重開機後角色沒有生效' }

$output = Invoke-RdsHost '略過'
$lines = @($output -split "`n" | Where-Object { $_.Trim() })
if (-not $lines[-1].StartsWith($notice, [StringComparison]::Ordinal)) { throw "仍沒有授權伺服器，結尾卻沒有提醒：`n$output" }

$variables = @{
    PROVISION_RDS_LICENSING_MODE    = 'per-device'
    PROVISION_RDS_LICENSE_SERVERS   = 'license.example.invalid,192.0.2.10'
    PROVISION_RDS_MULTIPLE_SESSIONS = 'allow'
}
foreach ($expected in '成功', '略過') {
    $output = Invoke-RdsHost $expected $variables
    if ($output -match '(?m)^提醒：') { throw "已有授權伺服器，不應該提醒：`n$output" }
}
$key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$single = [string][Microsoft.Win32.Registry]::GetValue($key, 'fSingleSessionPerUser', '')
if ($single -ne '0') { throw "帶入 allow 後 fSingleSessionPerUser 應該是 0，實際是 '$single'" }
exit 0
