# 套用後才加入的網卡要停用並能啟用回來；已不存在的網卡列出並略過。VM 必須提供兩張網卡。
# 以停用第二張網卡的裝置模擬移除與加入；停用後 Get-NetAdapter 不再列出它（待確認）
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$target = Join-Path (Split-Path $PSScriptRoot) 'ipv6.ps1'

function Stop-Case {
    param([string]$Message)
    [Console]::Error.WriteLine($Message)
    exit 1
}

function Invoke-Target {
    param([string]$Action)
    $ErrorActionPreference = 'Continue'
    $output = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script:target $Action 2>&1 | Out-String
    $code = $LASTEXITCODE
    [Console]::Out.WriteLine($output)
    if ($code -ne 0) { Stop-Case "$Action 失敗，結束碼 $code" }
    return $output
}

function Get-CaseAdapter {
    param([string]$Guid)
    Get-NetAdapter -ErrorAction Stop | Where-Object { [string]$_.InterfaceGuid -eq $Guid }
}

function Wait-CaseAdapter {
    param([string]$Guid, [bool]$Present)
    for ($i = 0; $i -lt 60; $i++) {
        if (($null -ne (Get-CaseAdapter $Guid)) -eq $Present) { return }
        Start-Sleep -Seconds 1
    }
    Stop-Case "等待網卡 $Guid 逾時（預期存在：$Present）"
}

function Assert-CaseBinding {
    param([string]$Guid, [bool]$Enabled)
    $adapter = Get-CaseAdapter $Guid
    $binding = @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop | Where-Object { $_.Name -eq $adapter.Name })
    if ($binding.Count -ne 1 -or [bool]$binding[0].Enabled -ne $Enabled) { Stop-Case "網卡 $Guid 的 IPv6 啟用狀態應為 $Enabled" }
}

$adapters = @(Get-NetAdapter -Physical -ErrorAction Stop | Sort-Object InterfaceGuid)
if ($adapters.Count -lt 2) { Stop-Case "需要兩張網卡，只找到 $($adapters.Count) 張" }
$first = [string]$adapters[0].InterfaceGuid
$second = [string]$adapters[1].InterfaceGuid
$device = [string]$adapters[1].PnPDeviceID

# 第一次套用時第二張不存在
Disable-PnpDevice -InstanceId $device -Confirm:$false -ErrorAction Stop
Wait-CaseAdapter $second $false
$null = Invoke-Target 'apply'
Enable-PnpDevice -InstanceId $device -Confirm:$false -ErrorAction Stop
Wait-CaseAdapter $second $true
Assert-CaseBinding $second $true
$null = Invoke-Target 'apply'
Assert-CaseBinding $second $false
$null = Invoke-Target 'restore'
Assert-CaseBinding $first $true
Assert-CaseBinding $second $true

# 還原時第二張已不存在
$null = Invoke-Target 'apply'
Disable-PnpDevice -InstanceId $device -Confirm:$false -ErrorAction Stop
Wait-CaseAdapter $second $false
$output = Invoke-Target 'restore'
if ($output -notlike "*$($second.Trim([char[]]'{}').ToLowerInvariant())*") { Stop-Case '還原沒有列出已不存在的網卡' }
Assert-CaseBinding $first $true
Enable-PnpDevice -InstanceId $device -Confirm:$false -ErrorAction Stop
exit 0
