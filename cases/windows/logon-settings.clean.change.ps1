# 還原後改成別的值：另外兩個元件已存在，一個內容不同，一個是沒有值的機碼
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$components = 'SOFTWARE\Microsoft\Active Setup\Installed Components'
$key = "HKEY_LOCAL_MACHINE\$components\{6EE02589-2DEB-44FE-9DF2-169A690C449C}"
[Microsoft.Win32.Registry]::SetValue($key, 'StubPath', "$([Environment]::SystemDirectory)\cmd.exe /c rem", 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'Version', '3', 'String')
[Microsoft.Win32.Registry]::SetValue($key, 'IsInstalled', 1, 'DWord')
[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey("$components\{026A6294-EE25-4469-A680-CAAC0267C582}").Dispose()
exit 0
