# 套用前把每個值改成非預設值，其中一個使用不同的型別
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$drive = [IO.Path]::GetPathRoot([Environment]::SystemDirectory)
$policy = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Explorer'
$recent = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'
$classes = 'HKEY_LOCAL_MACHINE\SOFTWARE\Classes'
$oneDrive = 'CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}'
$memory = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
[Microsoft.Win32.Registry]::SetValue($policy, 'HideRecentlyAddedApps', 0, 'DWord')
[Microsoft.Win32.Registry]::SetValue($policy, 'HideRecentJumplists', '0', 'String')
[Microsoft.Win32.Registry]::SetValue($recent, 'NoRecentDocsHistory', 0, 'DWord')
[Microsoft.Win32.Registry]::SetValue("$classes\$oneDrive", 'System.IsPinnedToNameSpaceTree', 1, 'DWord')
[Microsoft.Win32.Registry]::SetValue("$classes\Wow6432Node\$oneDrive", 'System.IsPinnedToNameSpaceTree', 1, 'DWord')
[Microsoft.Win32.Registry]::SetValue($memory, 'PagingFiles', [string[]]@("${drive}pagefile.sys 1024 2048"), 'MultiString')

# 支援休眠時改成與預設相反
$state = @(& (Join-Path (Split-Path $PSScriptRoot) 'system-tweaks.verify.ps1'))
if ($state -contains 'state: hibernate.supported=True') {
    $mode = if ($state -contains 'state: hibernate.file=True') { 'off' } else { 'on' }
    & "$env:SystemRoot\System32\powercfg.exe" /hibernate $mode
    if ($LASTEXITCODE -ne 0) { throw "powercfg /hibernate $mode 失敗，結束碼為 $LASTEXITCODE" }
}
exit 0
