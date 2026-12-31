# 讀回 rds-host 的狀態；不改動系統，不使用共用區段。
# 服務的狀態與寬限期的天數會自然改變，所以不列入 state 行
param([ValidateSet('applied')][string]$Expect)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# 不設定時 Get-WindowsFeature 會顯示進度
$ProgressPreference = 'SilentlyContinue'

$ruleName = 'provision-rdp-rds-host'
$serverKey = 'SYSTEM\CurrentControlSet\Control\Terminal Server'
$policyKey = 'SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
$state = @{}

# 型別與內容；機碼或值不存在時型別是 missing
function Read-Value {
    param([string]$Path, [string]$Name)
    $result = [pscustomobject]@{ Kind = 'missing'; Data = '' }
    $key = $machine.OpenSubKey($Path)
    if ($null -eq $key) { return $result }
    try {
        if ($key.GetValueNames() -contains $Name) {
            $result.Kind = [string]$key.GetValueKind($Name)
            $value = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $result.Data = @($value) -join ','
        }
    } finally {
        $key.Dispose()
    }
    return $result
}

# 重開機後服務可能還在啟動；逾時由下面的檢查回報
$serviceRunning = $true
if ($Expect -eq 'applied') {
    try {
        (Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(120))
    } catch {
        $serviceRunning = $false
    }
}

$deny = Read-Value $serverKey 'fDenyTSConnections'
$state['rdp.deny'] = if ($deny.Kind -eq 'missing') { 'missing' } else { $deny.Data }
$rules = @(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object { $_.Name -eq $ruleName })
$state['rule.exists'] = [string]($rules.Count -gt 0)
if ($rules.Count -gt 0) {
    $port = $rules[0] | Get-NetFirewallPortFilter -ErrorAction Stop
    $state['rule.action'] = [string]$rules[0].Action
    $state['rule.direction'] = [string]$rules[0].Direction
    $state['rule.enabled'] = [string]$rules[0].Enabled
    $state['rule.local-port'] = @($port.LocalPort) -join ','
    $state['rule.profile'] = [string]$rules[0].Profile
    $state['rule.protocol'] = [string]$port.Protocol
}

foreach ($name in 'LicensingMode', 'LicenseServers', 'fSingleSessionPerUser') {
    $value = Read-Value $policyKey $name
    $state["policy.$name.kind"] = $value.Kind
    $state["policy.$name.data"] = $value.Data
}

# 剛開機時元件服務可能還不能使用（實測：DISM 0xc0040009），所以重試
function Get-Feature {
    param([string]$Name)
    for ($attempt = 1; ; $attempt++) {
        try {
            return @(Get-WindowsFeature -Name $Name -ErrorAction Stop)
        } catch {
            if ($attempt -ge 6) { throw }
        }
        Start-Sleep -Seconds 10
    }
}

# Windows 10／11 沒有 Get-WindowsFeature
$isServer = (Read-Value 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'InstallationType').Data -eq 'Server'
foreach ($name in 'Remote-Desktop-Services', 'RDS-RD-Server') {
    $state["feature.$name"] = 'unsupported'
    if ($isServer) {
        $features = @(Get-Feature $name)
        $state["feature.$name"] = if ($features.Count -eq 1) { [string]$features[0].InstallState } else { 'missing' }
    }
}
$settings = @(Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName 'Win32_TerminalServiceSetting' -ErrorAction Stop)
# 1 是工作階段主機，0 是只供管理的遠端桌面
$state['terminal-server-mode'] = @($settings | ForEach-Object { [string]$_.TerminalServerMode }) -join ','

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    # 實測工具在套用並重開機之後才以 -Expect applied 執行，所以角色必須已經生效
    $rdpPort = Read-Value "$serverKey\WinStations\RDP-Tcp" 'PortNumber'
    $expected = [ordered]@{
        'feature.RDS-RD-Server'           = 'Installed'
        'feature.Remote-Desktop-Services' = 'Installed'
        'rdp.deny'                        = '0'
        'rule.exists'                     = 'True'
        'rule.action'                     = 'Allow'
        'rule.direction'                  = 'Inbound'
        'rule.enabled'                    = 'True'
        'rule.local-port'                 = $rdpPort.Data
        'rule.profile'                    = 'Any'
        'rule.protocol'                   = 'TCP'
        'terminal-server-mode'            = '1'
    }
    $unmet = @($expected.Keys | Where-Object { [string]$state[$_] -ne $expected[$_] })
    if (-not $serviceRunning) { $unmet += 'TermService' }
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
