# 讀回 7-Zip 的安裝紀錄與 7z.exe 的版本；不改動系統，不使用共用區段
# 名稱是 product.<登錄檢視的位元數>.<登錄項>，也列出別的來源
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$state = @{}
$count = 0
foreach ($bits in '64', '32') {
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', "Registry$bits")
    $uninstall = $base.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')
    if ($null -eq $uninstall) { continue }
    foreach ($code in $uninstall.GetSubKeyNames()) {
        $entry = $uninstall.OpenSubKey($code)
        if ($null -eq $entry) { continue }
        $name = [string]$entry.GetValue('DisplayName')
        if ($name -match '\A7-Zip(\s|\z)') {
            $state["product.$bits.$code"] = "$name $($entry.GetValue('DisplayVersion'))" -replace '\s+', ' '
            $count++
        }
        $entry.Dispose()
    }
}
$state['product.count'] = [string]$count

$file = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) '7-Zip\7z.exe'
$state['file.version'] = 'NotInstalled'
if (Test-Path -LiteralPath $file) {
    $info = (Get-Item -LiteralPath $file).VersionInfo
    $state['file.version'] = '{0}.{1:00}' -f $info.FileMajorPart, $info.FileMinorPart
}

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $unmet = @()
    if ($state['file.version'] -ne '26.07') { $unmet += 'file.version' }
    if ($count -ne 1) { $unmet += 'product.count' }
    $product = 'product.64.{23170F69-40C1-2702-2607-000001000000}'
    if (-not $state.ContainsKey($product)) { $unmet += $product }
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
