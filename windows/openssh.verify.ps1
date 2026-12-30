# 讀回 openssh 的狀態；不改動系統，不使用共用區段
param([ValidateSet('applied')][string]$Expect)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$ruleName = 'provision-openssh-22'
$state = @{}

# NotPresent、Staged 與 Removed 都是沒有安裝；等待重開機的狀態照原樣輸出
$capabilities = @(Get-WindowsCapability -Online -Name 'OpenSSH.*' -ErrorAction Stop)
foreach ($kind in 'Client', 'Server') {
    $values = @($capabilities | Where-Object { $_.Name -like "OpenSSH.$kind~*" } | ForEach-Object { [string]$_.State })
    $value = 'NotInstalled'
    foreach ($candidate in 'UninstallPending', 'InstallPending', 'Installed') {
        if ($values -contains $candidate) { $value = $candidate }
    }
    $state["capability.$($kind.ToLowerInvariant())"] = $value
}

$rules = @(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object { $_.Name -eq $ruleName })
$state['rule.exists'] = [string]($rules.Count -gt 0)
if ($rules.Count -gt 0) {
    $port = $rules[0] | Get-NetFirewallPortFilter -ErrorAction Stop
    $address = $rules[0] | Get-NetFirewallAddressFilter -ErrorAction Stop
    $state['rule.action'] = [string]$rules[0].Action
    $state['rule.direction'] = [string]$rules[0].Direction
    $state['rule.enabled'] = [string]$rules[0].Enabled
    $state['rule.local-port'] = @($port.LocalPort) -join ','
    $state['rule.profile'] = [string]$rules[0].Profile
    $state['rule.protocol'] = [string]$port.Protocol
    $state['rule.remote-address'] = @($address.RemoteAddress) -join ','
}

$service = Get-Service -Name 'sshd' -ErrorAction SilentlyContinue
$state['sshd.exists'] = [string]($null -ne $service)
if ($null -ne $service) {
    $key = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\sshd'
    $delayed = $null -ne $key.PSObject.Properties['DelayedAutostart'] -and $key.DelayedAutostart -eq 1
    $start = switch ($key.Start) {
        2 { if ($delayed) { 'AutomaticDelayed' } else { 'Automatic' } }
        3 { 'Manual' }
        4 { 'Disabled' }
        default { "Unknown$($key.Start)" }
    }
    # 剛開機時自動啟動的服務可能還沒有就緒，等到它執行或逾時（延遲啟動預設約 2 分鐘）
    $limit = if ($start -like 'Automatic*') { 240 } else { 0 }
    for ($i = 0; $i -lt $limit -and [string]$service.Status -ne 'Running'; $i++) {
        Start-Sleep -Seconds 1
        $service.Refresh()
    }
    $state['sshd.start'] = $start
    $state['sshd.status'] = [string]$service.Status
}

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $expected = [ordered]@{
        'capability.client' = 'Installed'
        'capability.server' = 'Installed'
        'rule.exists' = 'True'
        'rule.action' = 'Allow'
        'rule.direction' = 'Inbound'
        'rule.enabled' = 'True'
        'rule.local-port' = '22'
        'rule.profile' = 'Any'
        'rule.protocol' = 'TCP'
        'rule.remote-address' = 'Any'
        'sshd.exists' = 'True'
        'sshd.status' = 'Running'
    }
    $unmet = @($expected.Keys | Where-Object { [string]$state[$_] -ne $expected[$_] })
    if ([string]$state['sshd.start'] -notlike 'Automatic*') { $unmet += 'sshd.start' }
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
