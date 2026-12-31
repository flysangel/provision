# 還原後改成別的值：已有每使用者的授權設定，並允許同一使用者有多個工作階段；再套用並還原後要回到它們
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
[Microsoft.Win32.Registry]::SetValue($key, 'LicensingMode', 4, 'DWord')
[Microsoft.Win32.Registry]::SetValue($key, 'LicenseServers', 'other.example.invalid', 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'fSingleSessionPerUser', 0, 'DWord')
exit 0
