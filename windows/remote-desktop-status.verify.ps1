# 讀回遠端桌面、TermWrap、工作階段主機與 provision 的狀態；不改動系統，不使用共用區段。
# 狀態檢查沒有要套用的設定，案例以這些值執行前後相同，確認它沒有改動系統，也沒有重新啟動遠端桌面服務。
# -Expect applied 沒有另外要檢查的內容
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$state = @{}
$base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)

# 型別與內容；沒有權限時丟出例外，不當成不存在
function Get-RegistryText {
    param([string]$Path, [string]$Name)
    $key = $base.OpenSubKey($Path)
    if ($null -eq $key) { return '不存在' }
    try {
        if ($key.GetValueNames() -notcontains $Name) { return '不存在' }
        $value = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        return "$($key.GetValueKind($Name)) $(@($value) -join ',')"
    } finally {
        $key.Dispose()
    }
}

$server = 'SYSTEM\CurrentControlSet\Control\Terminal Server'
$policy = 'SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$termService = 'SYSTEM\CurrentControlSet\Services\TermService'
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

foreach ($name in 'fDenyTSConnections', 'fSingleSessionPerUser') { $state["server.$name"] = Get-RegistryText $server $name }
foreach ($name in 'fDenyTSConnections', 'fSingleSessionPerUser', 'LicensingMode', 'LicenseServers') {
    $state["policy.$name"] = Get-RegistryText $policy $name
}
foreach ($name in 'Type', 'Start') { $state["service.$name"] = Get-RegistryText $termService $name }
$state['service.ServiceDll'] = Get-RegistryText "$termService\Parameters" 'ServiceDll'

$service = Get-CimInstance -ClassName Win32_Service -Filter "Name='TermService'" -ErrorAction Stop
if ($null -eq $service) { throw '找不到 TermService' }
$state['service.state'] = $service.State
# 重新啟動服務後會不同
$state['service.process'] = $service.ProcessId

$directory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap'
$state['termwrap.directory'] = if ([IO.Directory]::Exists($directory)) { '存在' } else { '不存在' }
if ([IO.Directory]::Exists($directory)) {
    foreach ($file in [IO.Directory]::GetFiles($directory)) {
        $hash = Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop
        $state["termwrap.file.$([IO.Path]::GetFileName($file))"] = $hash.Hash.ToLowerInvariant()
    }
}

if ((Get-RegistryText 'SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'InstallationType') -ceq 'String Server') {
    $state['role'] = @(Get-Feature 'RDS-RD-Server')[0].InstallState
}

# provision 記下的項目狀態
$key = $base.OpenSubKey('SOFTWARE\provision')
$state['provision'] = if ($null -eq $key) { '不存在' } else { '存在' }
if ($null -ne $key) {
    foreach ($name in $key.GetSubKeyNames()) { $state["provision.$name"] = Get-RegistryText "SOFTWARE\provision\$name" 'Status' }
    $key.Dispose()
}
$base.Dispose()

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }
exit 0
