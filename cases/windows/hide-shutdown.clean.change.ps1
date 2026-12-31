# 還原後改成別的值：明確允許關機選項
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer', 'NoClose', 0, 'DWord')
exit 0
