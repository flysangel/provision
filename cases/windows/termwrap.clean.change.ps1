# 還原後改成別的值：遠端桌面已開啟，服務改為自動啟動並執行中
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server', 'fDenyTSConnections', 0, 'DWord')
Set-Service -Name 'TermService' -StartupType Automatic -ErrorAction Stop
Start-Service -Name 'TermService' -ErrorAction Stop
(Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(60))
exit 0
