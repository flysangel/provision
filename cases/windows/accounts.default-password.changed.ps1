# 改掉公開預設密碼後重跑：密碼不變，也不再提醒（US1-2、US1-9）。之後的步驟以新密碼登入，確認它仍有效
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Accounts {
    param([string]$Action)
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts $Action 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "$Action 的結束碼是 ${LASTEXITCODE}：`n$output" }
    return $output
}

# 由系統管理員更改，代替使用者自己更改；兩者都會更新密碼的變更時間
$secret = ConvertTo-SecureString -String $password -AsPlainText -Force
Set-LocalUser -Name 'bigred' -Password $secret -ErrorAction Stop
$before = (Get-LocalUser -Name 'bigred' -ErrorAction Stop).PasswordLastSet
$output = Invoke-Accounts 'apply'
if ($output -match '(?m)^提醒：') { throw "改掉密碼後仍然提醒：`n$output" }
if ((Get-LocalUser -Name 'bigred' -ErrorAction Stop).PasswordLastSet -ne $before) { throw '重跑更動了使用者改過的密碼' }
exit 0
