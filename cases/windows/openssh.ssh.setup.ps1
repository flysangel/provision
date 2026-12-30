# 受測腳本全程由 SSH 啟動，所以先裝好並啟動 sshd，等同原本就已安裝。
# 這時還原不會停止 sshd；還原途中連線中斷的情形由 disconnected 案例涵蓋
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

# 使用別的名稱，還原移除本專案的規則後仍可連線
$null = New-NetFirewallRule -Name 'provision-test-ssh' -DisplayName 'provision test ssh' -Direction Inbound -Action Allow `
    -Protocol TCP -LocalPort 22 -Profile Any -ErrorAction Stop
Set-Service -Name 'sshd' -StartupType Automatic -ErrorAction Stop
Start-Service -Name 'sshd' -ErrorAction Stop
