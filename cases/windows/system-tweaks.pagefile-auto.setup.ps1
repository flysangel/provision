# pagefile 由系統自動管理；不依賴映像的預設值
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$memory = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
[Microsoft.Win32.Registry]::SetValue($memory, 'PagingFiles', [string[]]@('?:\pagefile.sys'), 'MultiString')
exit 0
