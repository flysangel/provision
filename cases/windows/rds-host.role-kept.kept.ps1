# 還原並重開機後，套用前就有的角色仍已安裝且生效（US3-16）；遠端登入由下一個步驟確認
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'

# 剛開機時元件服務可能還不能使用（實測：DISM 0xc0040009），所以重試
function Get-Feature {
    param([string]$Name)
    for ($attempt = 1; ; $attempt++) {
        try {
            return @(Get-WindowsFeature -Name $Name -ErrorAction Stop)
        } catch {
            if ($attempt -ge 6) { throw }
        }
        Start-Sleep -Seconds 10
    }
}

$feature = @(Get-Feature 'RDS-RD-Server')[0]
if ([string]$feature.InstallState -ne 'Installed') { throw "角色的狀態是 $($feature.InstallState)" }
$setting = Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName 'Win32_TerminalServiceSetting' -ErrorAction Stop
if ([string]$setting.TerminalServerMode -ne '1') { throw '重開機後角色沒有生效' }
exit 0
