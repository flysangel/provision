# 原本停用、套用後被人啟用的網卡，還原時要設回停用（FR-016）
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$target = Join-Path (Split-Path $PSScriptRoot) 'ipv6.ps1'

function Get-CaseBinding {
    $adapter = @(Get-NetAdapter -Physical -ErrorAction Stop | Sort-Object InterfaceGuid)[0]
    @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop | Where-Object { $_.Name -eq $adapter.Name })[0]
}

function Invoke-Target {
    param([string]$Action)
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:target $Action | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Action 失敗，結束碼 $LASTEXITCODE" }
}

Get-CaseBinding | Disable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
Invoke-Target 'apply'
Get-CaseBinding | Enable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
Invoke-Target 'restore'
if ((Get-CaseBinding).Enabled) { throw '原本停用的網卡在還原後仍啟用' }
exit 0
