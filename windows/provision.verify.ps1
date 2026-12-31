# 讀回每個設定項目的登錄狀態；不改動系統，不使用共用區段。項目來自同目錄的 menu.json。
# 只表示 provision 記下的狀態，各項的實際設定由該項目的驗證腳本讀回。
# -Expect applied 依同目錄的 flags.json：旗標開啟的項目必須是 applied，關閉的必須沒有狀態。
# 原本就有別的來源的 7-Zip 時，7zip 會略過而沒有狀態，也算不符：
# 乾淨的 VM 不應該發生，放寬它會漏掉真正沒有執行的情形
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$menu = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'menu.json')))
$state = @{}
$base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
foreach ($item in @($menu)) {
    $status = ''
    # 機碼不存在時是 $null；沒有權限時丟出例外，不當成不存在
    $key = $base.OpenSubKey("SOFTWARE\provision\$($item.name)")
    if ($null -ne $key) {
        $status = [string]$key.GetValue('Status')
        $key.Dispose()
    }
    $state["item.$($item.name)"] = if ($status) { $status } else { 'missing' }
}
$base.Dispose()

[string[]]$names = @($state.Keys)
if ($names.Count -eq 0) { throw 'menu.json 沒有項目' }
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $flags = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'flags.json')))
    $unmet = @(foreach ($item in @($menu)) {
            $flag = $flags.PSObject.Properties[$item.name]
            if ($null -eq $flag) { throw "flags.json 沒有 $($item.name)" }
            $expected = if ($flag.Value) { 'applied' } else { 'missing' }
            if ($state["item.$($item.name)"] -cne $expected) { "item.$($item.name)" }
        })
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
