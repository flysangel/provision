# 原本就已安裝 OpenSSH，sshd 是手動且停止（US2-3）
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
Set-Service -Name 'sshd' -StartupType Manual -ErrorAction Stop
