# 還原後改成別的值：只設定部分值
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$au = "$policy\AU"
if (-not (Test-Path -LiteralPath $au)) { $null = New-Item -Path $au -Force }

$null = New-ItemProperty -LiteralPath $policy -Name 'WUServer' -PropertyType String `
    -Value 'http://wsus-changed.example.invalid:8531' -Force
$null = New-ItemProperty -LiteralPath $au -Name 'UseWUServer' -PropertyType DWord -Value 0 -Force
$null = New-ItemProperty -LiteralPath $au -Name 'NoAutoUpdate' -PropertyType DWord -Value 0 -Force
