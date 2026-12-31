# 非預設值：遠端桌面原本就已開啟，服務執行中；還原後要保持開啟
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server', 'fDenyTSConnections', 0, 'DWord')
Start-Service -Name 'TermService' -ErrorAction Stop
(Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(60))
exit 0
