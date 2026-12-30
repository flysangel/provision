# 讀回 ipv6 的狀態；不改動系統，不使用共用區段
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$state = @{}
$bindings = @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop)
foreach ($adapter in @(Get-NetAdapter -ErrorAction Stop)) {
    $binding = @($bindings | Where-Object { $_.Name -eq $adapter.Name })
    if ($binding.Count -eq 0) { continue }
    $guid = ([string]$adapter.InterfaceGuid).Trim([char[]]'{}').ToLowerInvariant()
    $state["adapter.$guid"] = [string][bool]$binding[0].Enabled
}
# 沒有任何網卡時仍有一行
$state['adapters'] = [string]$state.Count

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $unmet = @($names | Where-Object { $state[$_] -eq 'True' })
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
