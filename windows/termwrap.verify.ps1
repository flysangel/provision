# 讀回 termwrap 的狀態；不改動系統，不使用共用區段。不輸出工作階段編號、PID 與時間
param([ValidateSet('applied')][string]$Expect)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$ruleName = 'provision-rdp-termwrap'
$taskName = 'provision-termwrap'
$directory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap'
# 與 windows/lib/remote-desktop.ps1 的固定值相同；換版本時一起更新
$hashes = [ordered]@{
    'TermWrap.dll' = '0d213d44a0fe0e6d174d81d7d986c29d306466f460e429b1b946d994f562a2d4'
    'Zydis.dll'    = 'afbdbaf38b8f2789731ab83700b1f4f0095056c3f073288cfe773a103ddbdf81'
}
$machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
$state = @{}

# 型別與內容；機碼或值不存在時兩者都是 missing
function Read-Value {
    param([string]$Path, [string]$Name)
    $result = [pscustomobject]@{ Kind = 'missing'; Data = 'missing' }
    $key = $machine.OpenSubKey($Path)
    if ($null -eq $key) { return $result }
    try {
        if ($key.GetValueNames() -contains $Name) {
            $result.Kind = [string]$key.GetValueKind($Name)
            $result.Data = [string]$key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }
    } finally {
        $key.Dispose()
    }
    return $result
}

function Get-HashText {
    param([string]$Path)
    if (-not [IO.File]::Exists($Path)) { return 'missing' }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}

$state['rdp.deny'] = (Read-Value 'SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections').Data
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

$serviceKey = 'SYSTEM\CurrentControlSet\Services\TermService'
$serviceDll = Read-Value "$serviceKey\Parameters" 'ServiceDll'
$state['service-dll.kind'] = $serviceDll.Kind
$state['service-dll.data'] = $serviceDll.Data
$state['service.type'] = (Read-Value $serviceKey 'Type').Data
$state['service.start'] = (Read-Value $serviceKey 'Start').Data
# 還原會把服務設回原本的執行或停止，所以列入比較
$state['service.status'] = [string](Get-Service -Name 'TermService' -ErrorAction Stop).Status

$state['directory.exists'] = [string][IO.Directory]::Exists($directory)
foreach ($name in $hashes.Keys) { $state["file.$($name.ToLowerInvariant())"] = Get-HashText (Join-Path $directory $name) }
$state['termsrv.sha256'] = Get-HashText (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll')
$task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
$state['task.exists'] = [string]($null -ne $task)

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $library = Join-Path $directory 'TermWrap.dll'
    $rdpPort = (Read-Value 'SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'PortNumber').Data
    $expected = [ordered]@{
        'directory.exists'  = 'True'
        'file.termwrap.dll' = $hashes['TermWrap.dll']
        'file.zydis.dll'    = $hashes['Zydis.dll']
        'rdp.deny'          = '0'
        'rule.exists'       = 'True'
        'rule.action'       = 'Allow'
        'rule.direction'    = 'Inbound'
        'rule.enabled'      = 'True'
        'rule.local-port'   = $rdpPort
        'rule.profile'      = 'Any'
        'rule.protocol'     = 'TCP'
        'service-dll.data'  = $library
        'service-dll.kind'  = 'ExpandString'
        'service.status'    = 'Running'
        'task.exists'       = 'False'
    }
    $unmet = @($expected.Keys | Where-Object { [string]$state[$_] -ne $expected[$_] })

    $listeners = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    if (@($listeners | Where-Object { [string]$_.Port -eq $rdpPort }).Count -eq 0) { $unmet += '遠端桌面的埠沒有接聽' }

    $loaded = @()
    try {
        # 只影響這個行程：啟用 SeDebugPrivilege 才能列出服務的模組
        [Diagnostics.Process]::EnterDebugMode()
        $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='TermService'" -ErrorAction Stop
        if ($service.ProcessId -ne 0) {
            $modules = @(Get-Process -Id $service.ProcessId -Module -ErrorAction Stop)
            $loaded = @($modules | Where-Object { $_.FileName -eq $library })
        }
        if ($loaded.Count -eq 0) { $unmet += '服務沒有載入 TermWrap.dll' }
    } catch {
        $unmet += "無法列出服務的模組：$($_.Exception.Message)"
    }

    if ($unmet.Count -gt 0) {
        # 沒有主控台時不能設定 OutputEncoding，所以直接寫入 UTF-8 的位元組
        $bytes = (New-Object System.Text.UTF8Encoding $false).GetBytes("不符合預期狀態：$($unmet -join ' ')`r`n")
        $stream = [Console]::OpenStandardError()
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush()
        exit 1
    }
}
exit 0
