# 讀回 logon-settings 在預設（三項都註冊）下的狀態；不改動系統，不使用共用區段。
# 只看機器層級的註冊；使用者登入後的值由案例檢查
param([ValidateSet('applied')][string]$Expect)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$program = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\logon-settings.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$components = [ordered]@{
    'this-pc'            = '{2FDCCDF9-C0F4-43A9-808F-C789B0DAC471}'
    'file-extensions'    = '{6EE02589-2DEB-44FE-9DF2-169A690C449C}'
    'taskbar-thumbnails' = '{026A6294-EE25-4469-A680-CAAC0267C582}'
}
$machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
$state = @{}

# 型別與內容，例如 DWord:1；值不存在時是 missing
function Read-Value {
    param([Microsoft.Win32.RegistryKey]$Key, [string]$Name)
    if ($Key.GetValueNames() -notcontains $Name) { return 'missing' }
    $data = $Key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    return "$($Key.GetValueKind($Name)):$data"
}

foreach ($id in $components.Keys) {
    $key = $machine.OpenSubKey("SOFTWARE\Microsoft\Active Setup\Installed Components\$($components[$id])")
    $state["component.$id.exists"] = [string]($null -ne $key)
    if ($null -eq $key) { continue }
    try {
        $state["component.$id.description"] = Read-Value $key ''
        $state["component.$id.is-installed"] = Read-Value $key 'IsInstalled'
        $state["component.$id.stub-path"] = Read-Value $key 'StubPath'
        $state["component.$id.version"] = Read-Value $key 'Version'
        $state["component.$id.value-count"] = [string]$key.ValueCount
        $state["component.$id.subkey-count"] = [string]$key.SubKeyCount
    } finally {
        $key.Dispose()
    }
}
$state['program.exists'] = [string][IO.File]::Exists($program)

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $expected = [ordered]@{ 'program.exists' = 'True' }
    foreach ($id in $components.Keys) {
        $expected["component.$id.exists"] = 'True'
        $expected["component.$id.is-installed"] = 'DWord:1'
        $expected["component.$id.stub-path"] = "String:`"$powershell`" -NoProfile -NonInteractive -WindowStyle Hidden " +
            "-ExecutionPolicy Bypass -File `"$program`" $id"
        $expected["component.$id.version"] = 'String:1'
        $expected["component.$id.value-count"] = '4'
        $expected["component.$id.subkey-count"] = '0'
    }
    $unmet = @($expected.Keys | Where-Object { [string]$state[$_] -ne $expected[$_] })
    foreach ($id in $components.Keys) {
        if ([string]$state["component.$id.description"] -notlike 'String:?*') { $unmet += "component.$id.description" }
    }
    if ([IO.File]::Exists($program)) {
        # 沒有 BOM 時 Windows PowerShell 5.1 會以系統的字碼頁讀取
        $bytes = [IO.File]::ReadAllBytes($program)
        if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) { $unmet += 'program.bom' }
        $text = [IO.File]::ReadAllText($program)
        foreach ($value in 'LaunchTo', 'HideFileExt', 'ExtendedUIHoverTime') {
            if (-not $text.Contains("'$value'")) { $unmet += "program.$value" }
        }
    }
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
