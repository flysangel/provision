# 非預設值：this-pc 的元件已存在，但內容不同，而且多一個值；還原後要回到它
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Active Setup\Installed Components\{2FDCCDF9-C0F4-43A9-808F-C789B0DAC471}'
[Microsoft.Win32.Registry]::SetValue($key, '', 'provision case', 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'StubPath', '%SystemRoot%\System32\cmd.exe /c rem', 'ExpandString')
[Microsoft.Win32.Registry]::SetValue($key, 'Version', '2,0', 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'IsInstalled', 0, 'DWord')
[Microsoft.Win32.Registry]::SetValue($key, 'Locale', '*', 'String')
exit 0
