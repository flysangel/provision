# 套用後才加入的網卡要停用並能啟用回來；已不存在的網卡列出並略過。VM 必須提供兩張網卡。
# 以移除裝置與重新掃描模擬；停用裝置不行，Get-NetAdapter 仍會列出它。重新出現的網卡有新的 GUID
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

# 第二張網卡沒有對外連線，移除它不影響取得發佈檔案；位址由 tools/environments/windows_vm.py 固定
function Get-CaseSecond {
    Get-NetAdapter -ErrorAction Stop | Where-Object { $_.MacAddress -eq '52-54-00-50-56-02' }
}

function Invoke-CasePnp {
    param([string[]]$Arguments)
    $ErrorActionPreference = 'Continue'
    $output = & "$([Environment]::SystemDirectory)\pnputil.exe" $Arguments 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { Stop-Case "pnputil $($Arguments -join ' ') 失敗，結束碼 ${LASTEXITCODE}：$output" }
}

function Remove-CaseSecond {
    Invoke-CasePnp @('/remove-device', [string](Get-CaseSecond).PnPDeviceID)
    for ($i = 0; $i -lt 60; $i++) {
        if ($null -eq (Get-CaseSecond)) { return }
        Start-Sleep -Seconds 1
    }
    Stop-Case '等待第二張網卡消失逾時'
}

# 回傳新的 GUID
function Add-CaseSecond {
    Invoke-CasePnp @('/scan-devices')
    for ($i = 0; $i -lt 60; $i++) {
        $adapter = Get-CaseSecond
        if ($null -ne $adapter) {
            $binding = @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop | Where-Object { $_.Name -eq $adapter.Name })
            if ($binding.Count -eq 1) { return [string]$adapter.InterfaceGuid }
        }
        Start-Sleep -Seconds 1
    }
    Stop-Case '等待第二張網卡出現逾時'
}

function Assert-CaseBinding {
    param([string]$Guid, [bool]$Enabled)
    $adapter = Get-CaseAdapter $Guid
    $binding = @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop | Where-Object { $_.Name -eq $adapter.Name })
    if ($binding.Count -ne 1 -or [bool]$binding[0].Enabled -ne $Enabled) { Stop-Case "網卡 $Guid 的 IPv6 啟用狀態應為 $Enabled" }
}

$adapters = @(Get-NetAdapter -Physical -ErrorAction Stop)
if ($adapters.Count -ne 2 -or $null -eq (Get-CaseSecond)) { Stop-Case "需要兩張網卡，只找到 $($adapters.Count) 張" }
$first = [string]($adapters | Where-Object { $_.InterfaceGuid -ne (Get-CaseSecond).InterfaceGuid }).InterfaceGuid

# 第一次套用時第二張不存在
Remove-CaseSecond
$null = Invoke-Target 'apply'
$second = Add-CaseSecond
Assert-CaseBinding $second $true
$null = Invoke-Target 'apply'
Assert-CaseBinding $second $false
$null = Invoke-Target 'restore'
Assert-CaseBinding $first $true
Assert-CaseBinding $second $true

# 還原時第二張已不存在
$null = Invoke-Target 'apply'
Remove-CaseSecond
$output = Invoke-Target 'restore'
if ($output -notlike "*$($second.Trim([char[]]'{}').ToLowerInvariant())*") { Stop-Case '還原沒有列出已不存在的網卡' }
Assert-CaseBinding $first $true
$null = Add-CaseSecond
exit 0
