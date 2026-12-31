# 套用前全部網卡都已停用 IPv6：還原後仍要停用
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$bindings = @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop)
if ($bindings.Count -eq 0) {
    [Console]::Error.WriteLine('沒有任何網卡有 IPv6 繫結')
    exit 1
}
$bindings | Disable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
exit 0
