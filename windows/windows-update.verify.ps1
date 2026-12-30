# 讀回 windows-update 的狀態；不改動系統，不使用共用區段
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$policy = 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$keys = @{ 'key.policy' = $policy; 'key.au' = "$policy\AU" }
$values = @{
    'key.policy' = @('WUServer', 'WUStatusServer', 'UpdateServiceUrlAlternate')
    'key.au' = @('UseWUServer', 'NoAutoUpdate')
}

$state = @{}
$base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
foreach ($id in $keys.Keys) {
    $key = $base.OpenSubKey($keys[$id])
    $state[$id] = if ($null -eq $key) { '不存在' } else { '存在' }
    foreach ($name in $values[$id]) {
        $text = '不存在'
        if ($null -ne $key -and $key.GetValueNames() -contains $name) {
            $kind = [string]$key.GetValueKind($name)
            $data = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            $content = if ($data -is [byte[]]) {
                [Convert]::ToBase64String($data)
            } elseif ($data -is [string[]]) {
                "$($data.Count):$($data -join '|')"
            } else {
                [string]$data
            }
            $text = "${kind}:$($content.Replace("`r", '\r').Replace("`n", '\n'))"
        }
        $state["value.$name"] = $text
    }
    if ($null -ne $key) { $key.Dispose() }
}
$base.Dispose()

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $expected = [ordered]@{
        'value.NoAutoUpdate' = 'DWord:1'
        'value.UpdateServiceUrlAlternate' = '不存在'
        'value.UseWUServer' = '不存在'
        'value.WUServer' = '不存在'
        'value.WUStatusServer' = '不存在'
    }
    $unmet = @($expected.Keys | Where-Object { $state[$_] -cne $expected[$_] })
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
