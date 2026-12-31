# 非預設值：遠端桌面已開啟、已有 AutoRun，也已有同名的 bigred，但它不是管理員
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server', 'fDenyTSConnections', 0, 'DWord')
Start-Service -Name 'TermService' -ErrorAction Stop
[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Command Processor', 'AutoRun', '@set CASE_AUTORUN=1', 'String')

# 之後不需要這個密碼，所以不保留
$secret = ConvertTo-SecureString -String ('Aa1-' + [Guid]::NewGuid().ToString('N')) -AsPlainText -Force
$null = New-LocalUser -Name 'bigred' -Password $secret -PasswordNeverExpires -ErrorAction Stop
Add-LocalGroupMember -SID 'S-1-5-32-545' -Member 'bigred' -ErrorAction Stop
exit 0
