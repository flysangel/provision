# 非預設值：原本指向 WSUS，且明確啟用自動更新
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$au = "$policy\AU"
# 已存在的機碼不能用 New-Item -Force，會清掉原有內容
if (-not (Test-Path -LiteralPath $au)) { $null = New-Item -Path $au -Force }

$server = 'http://wsus.example.invalid:8530'
foreach ($name in 'WUServer', 'WUStatusServer', 'UpdateServiceUrlAlternate') {
    $null = New-ItemProperty -LiteralPath $policy -Name $name -PropertyType String -Value $server -Force
}
$null = New-ItemProperty -LiteralPath $au -Name 'UseWUServer' -PropertyType DWord -Value 1 -Force
$null = New-ItemProperty -LiteralPath $au -Name 'NoAutoUpdate' -PropertyType DWord -Value 0 -Force
