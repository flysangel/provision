# 套用前就有角色，也已由 accounts 開啟遠端桌面；角色不是由 rds-host 安裝的（US3-16）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Accounts {
    $ErrorActionPreference = 'Continue'
    $env:PROVISION_ACCOUNTS = '[{"name": "alice", "groups": []}]'
    $env:PROVISION_ALICE_PASSWORD = $password
    try {
        $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts apply 2>&1 |
                ForEach-Object { [string]$_ }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        Remove-Item -LiteralPath 'Env:PROVISION_ACCOUNTS', 'Env:PROVISION_ALICE_PASSWORD'
    }
    if ($output.Contains($password)) { throw '輸出含有密碼' }
    if ($code -ne 0) { throw "accounts 的結束碼是 ${code}：`n$output" }
}

Invoke-Accounts
# 重開機由下一個步驟進行；需要重開機的警告不是錯誤
$result = Install-WindowsFeature -Name 'RDS-RD-Server' -WarningAction SilentlyContinue -ErrorAction Stop
if (-not $result.Success) { throw "無法安裝角色：$($result.ExitCode)" }
exit 0
