# 非預設值：已安裝 OpenSSH 但 sshd 停用，同名規則已存在但停用且只限私人網路
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

foreach ($capability in @(Get-WindowsCapability -Online -Name 'OpenSSH.*' -ErrorAction Stop)) {
    if ([string]$capability.State -ne 'Installed') {
        $null = Add-WindowsCapability -Online -Name $capability.Name -ErrorAction Stop
    }
}
$ready = @(Get-WindowsCapability -Online -Name 'OpenSSH.*' -ErrorAction Stop | Where-Object { [string]$_.State -eq 'Installed' })
if ($ready.Count -ne 2) { throw 'OpenSSH 的 Client 與 Server 沒有都安裝完成' }

Stop-Service -Name 'sshd' -Force -ErrorAction Stop
Set-Service -Name 'sshd' -StartupType Disabled -ErrorAction Stop
$null = New-NetFirewallRule -Name 'provision-openssh-22' -DisplayName 'provision test' -Direction Inbound -Action Allow `
    -Protocol TCP -LocalPort 22 -Profile Private -Enabled False -ErrorAction Stop
