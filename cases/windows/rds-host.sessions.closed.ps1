# 移除角色並重開機後，遠端桌面仍是套用前的關閉狀態；Windows 移除角色時會另外排定重開機後的設定（research.md R9）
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
if ([string]$feature.InstallState -eq 'Installed') { throw '角色沒有移除' }
$key = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server'
$deny = [string][Microsoft.Win32.Registry]::GetValue($key, 'fDenyTSConnections', '')
if ($deny -ne '1') { throw "重開機後遠端桌面應該是關閉，fDenyTSConnections 是「$deny」" }
exit 0
