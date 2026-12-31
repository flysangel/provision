# 改回公開預設值，不重跑；下一步的 SSH 登入必須再次提醒（FR-003）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$secret = ConvertTo-SecureString -String 'Provision-2026' -AsPlainText -Force
Set-LocalUser -Name 'bigred' -Password $secret -ErrorAction Stop
exit 0
