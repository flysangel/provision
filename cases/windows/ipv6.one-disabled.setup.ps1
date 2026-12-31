# 兩張網卡，其中一張原本就停用 IPv6（US2-1）。VM 必須提供兩張網卡
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$adapters = @(Get-NetAdapter -Physical -ErrorAction Stop | Sort-Object InterfaceGuid)
if ($adapters.Count -lt 2) {
    [Console]::Error.WriteLine("需要兩張網卡，只找到 $($adapters.Count) 張")
    exit 1
}
$bindings = @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop)
$first = @($bindings | Where-Object { $_.Name -eq $adapters[0].Name })
$second = @($bindings | Where-Object { $_.Name -eq $adapters[1].Name })
$first[0] | Enable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
$second[0] | Disable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
exit 0
