# 還原並重開機後，套用前就有的角色仍已安裝且生效（US3-16）；遠端登入由下一個步驟確認
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'

$feature = @(Get-WindowsFeature -Name 'RDS-RD-Server' -ErrorAction Stop)[0]
if ([string]$feature.InstallState -ne 'Installed') { throw "角色的狀態是 $($feature.InstallState)" }
$setting = Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName 'Win32_TerminalServiceSetting' -ErrorAction Stop
if ([string]$setting.TerminalServerMode -ne '1') { throw '重開機後角色沒有生效' }
exit 0
