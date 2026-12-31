# 還原後改成別的值：停用一張網卡的 IPv6
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$adapter = @(Get-NetAdapter -Physical -ErrorAction Stop | Sort-Object InterfaceGuid)[0]
$binding = @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop | Where-Object { $_.Name -eq $adapter.Name })
$binding[0] | Disable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
exit 0
