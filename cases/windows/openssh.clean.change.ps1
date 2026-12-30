# 還原後改成別的值：同名規則已存在但停用且只限網域；內建 sshd 的系統另把它停用
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$null = New-NetFirewallRule -Name 'provision-openssh-22' -DisplayName 'provision test' -Direction Inbound -Action Allow `
    -Protocol TCP -LocalPort 22 -Profile Domain -Enabled False -ErrorAction Stop

if ($null -ne (Get-Service -Name 'sshd' -ErrorAction SilentlyContinue)) {
    Stop-Service -Name 'sshd' -Force -ErrorAction Stop
    Set-Service -Name 'sshd' -StartupType Disabled -ErrorAction Stop
}
