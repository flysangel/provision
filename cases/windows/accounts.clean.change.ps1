# 還原後改成別的值：遠端桌面已開啟、AutoRun 是另一種型別，並已有群組齊全的 bigred
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ($null -ne (Get-LocalUser | Where-Object { $_.Name -eq 'bigred' })) { throw '還原後仍有 bigred' }
[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server', 'fDenyTSConnections', 0, 'DWord')
Start-Service -Name 'TermService' -ErrorAction Stop
[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Command Processor', 'AutoRun', '@set CASE_AUTORUN=%SystemRoot%', 'ExpandString')

# 之後不需要這個密碼，所以不保留
$secret = ConvertTo-SecureString -String ('Aa1-' + [Guid]::NewGuid().ToString('N')) -AsPlainText -Force
$null = New-LocalUser -Name 'bigred' -Password $secret -PasswordNeverExpires -ErrorAction Stop
foreach ($group in 'S-1-5-32-544', 'S-1-5-32-555') { Add-LocalGroupMember -SID $group -Member 'bigred' -ErrorAction Stop }
exit 0
