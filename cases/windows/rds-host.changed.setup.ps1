# 非預設值：遠端桌面已開啟，三個政策值也已設定，而且都與這個案例帶入的不同；還原後要回到它們
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server', 'fDenyTSConnections', 0, 'DWord')
Start-Service -Name 'TermService' -ErrorAction Stop

$key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
[Microsoft.Win32.Registry]::SetValue($key, 'LicensingMode', 4, 'DWord')
[Microsoft.Win32.Registry]::SetValue($key, 'LicenseServers', 'other.example.invalid', 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'fSingleSessionPerUser', 1, 'DWord')
exit 0
