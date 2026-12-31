# 讀回 hide-shutdown 的狀態；不改動系統，不使用共用區段
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$value = 'missing'
$machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
$key = $machine.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer')
if ($null -ne $key) {
    if (@($key.GetValueNames()) -contains 'NoClose') { $value = "$($key.GetValueKind('NoClose')):$($key.GetValue('NoClose'))" }
    $key.Dispose()
}
$machine.Dispose()

"state: explorer.key=$($null -ne $key)"
"state: explorer.NoClose=$value"

if ($Expect -eq 'applied' -and $value -ne 'DWord:1') {
    [Console]::Error.WriteLine("不符合預期狀態：explorer.NoClose=$value")
    exit 1
}
exit 0
