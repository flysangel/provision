# 讀回 provision 的狀態機碼與狀態目錄；不改動系統，不使用共用區段。
# 選單本身沒有要套用的設定。任何項目套用時都會先寫下狀態，所以這些值不變就表示選單沒有執行項目；
# 直接改動系統而不經過項目腳本的情形不在檢查範圍。-Expect applied 沒有另外要檢查的內容
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$state = @{}
$directory = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'provision\state'
$state['directory'] = if ([IO.Directory]::Exists($directory)) { '存在' } else { '不存在' }

$base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
$key = $base.OpenSubKey('SOFTWARE\provision')
$state['key'] = if ($null -eq $key) { '不存在' } else { '存在' }
if ($null -ne $key) {
    foreach ($name in $key.GetSubKeyNames()) {
        $item = $key.OpenSubKey($name)
        $state["item.$name"] = [string]$item.GetValue('Status', '不存在')
        $item.Dispose()
    }
    $key.Dispose()
}
$base.Dispose()

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }
exit 0
