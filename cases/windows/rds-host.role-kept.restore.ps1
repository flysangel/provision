# 已有角色時套用再還原：全部狀態回到套用前，角色保留（US3-16）；沒有網域時每使用者模式要說明需要 Active Directory（Edge）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Script {
    param([string]$Name, [string[]]$Arguments = @(), [hashtable]$Variables = @{})
    $ErrorActionPreference = 'Continue'
    foreach ($key in $Variables.Keys) { Set-Item -LiteralPath "Env:$key" -Value $Variables[$key] }
    try {
        $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $Name) @Arguments 2>&1 |
                ForEach-Object { [string]$_ }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        foreach ($key in $Variables.Keys) { Remove-Item -LiteralPath "Env:$key" }
    }
    if ($code -ne 0) { throw "$Name $Arguments 的結束碼是 ${code}：`n$output" }
    return $output
}

function Get-State {
    $output = Invoke-Script 'rds-host.verify.ps1'
    $states = @($output -split "`n" | Where-Object { $_ -like 'state: *' }) -join "`n"
    if (-not $states) { throw "驗證腳本沒有輸出狀態：`n$output" }
    return $states
}

function Assert-Role {
    $feature = @(Get-WindowsFeature -Name 'RDS-RD-Server' -ErrorAction Stop)[0]
    if ([string]$feature.InstallState -ne 'Installed') { throw "角色的狀態是 $($feature.InstallState)" }
}

Assert-Role
$before = Get-State
$output = Invoke-Script 'rds-host.ps1' @('apply') @{
    PROVISION_RDS_LICENSING_MODE    = 'per-user'
    PROVISION_RDS_LICENSE_SERVERS   = 'license.example.invalid'
    PROVISION_RDS_MULTIPLE_SESSIONS = 'allow'
}
if ($output -notmatch '(?m)^成功：') { throw "套用沒有回報成功：`n$output" }
if (-not $output.Contains('Active Directory')) { throw "沒有說明每使用者模式需要 Active Directory：`n$output" }
$key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$mode = [string][Microsoft.Win32.Registry]::GetValue($key, 'LicensingMode', '')
if ($mode -ne '4') { throw "仍應依指定設定，LicensingMode 應該是 4，實際是 '$mode'" }

$output = Invoke-Script 'rds-host.ps1' @('restore')
if ($output -notmatch '(?m)^成功：') { throw "還原沒有回報成功：`n$output" }
Assert-Role
$after = Get-State
if ($after -cne $before) { throw "還原後的狀態不同，套用前：`n$before`n還原後：`n$after" }
exit 0
