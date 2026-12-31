# 非預設值：NoClose 已存在，但型別與內容都不同；還原後要回到它
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer', 'NoClose', '0', 'String')
exit 0
