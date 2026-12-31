# PagingFiles 有兩行。VM 只有一個磁碟，第二行放在同一磁碟的另一個目錄；
# 待確認：這些系統是否真的會使用第二個檔案，本案例只核對設定值完整設回
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$drive = [IO.Path]::GetPathRoot([Environment]::SystemDirectory)
$directory = "${drive}provision-pagefile"
[void][IO.Directory]::CreateDirectory($directory)
$memory = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
[string[]]$lines = "${drive}pagefile.sys 512 1024", "$directory\pagefile.sys 128 256"
[Microsoft.Win32.Registry]::SetValue($memory, 'PagingFiles', $lines, 'MultiString')
exit 0
