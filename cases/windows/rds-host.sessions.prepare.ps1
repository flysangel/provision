# 建立三個帳號，再不帶任何授權設定套用：安裝角色、說明要重開機，並在結尾提醒寬限期（US3-11、US3-13）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$notice = '提醒：沒有設定 RDS 授權伺服器；需要 RDS CAL，寬限期是 120 天，到期後會拒絕連線'

function Invoke-Script {
    param([string]$Name, [hashtable]$Variables = @{})
    $ErrorActionPreference = 'Continue'
    foreach ($key in $Variables.Keys) { Set-Item -LiteralPath "Env:$key" -Value $Variables[$key] }
    try {
        $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $Name) apply 2>&1 |
                ForEach-Object { [string]$_ }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        foreach ($key in $Variables.Keys) { Remove-Item -LiteralPath "Env:$key" }
    }
    if ($output.Contains($password)) { throw '輸出含有密碼' }
    if ($code -ne 0) { throw "${Name} 的結束碼是 ${code}：`n$output" }
    if ($output -notmatch '(?m)^成功：') { throw "${Name} 沒有回報成功：`n$output" }
    return $output
}

$null = Invoke-Script 'accounts.ps1' @{
    PROVISION_ACCOUNTS       = '[{"name": "alice", "groups": []}, {"name": "bob", "groups": []}, {"name": "carol", "groups": []}]'
    PROVISION_ALICE_PASSWORD = $password
    PROVISION_BOB_PASSWORD   = $password
    PROVISION_CAROL_PASSWORD = $password
}

$output = Invoke-Script 'rds-host.ps1'
if (-not $output.Contains('需要重開機後才會生效')) { throw "沒有說明要重開機：`n$output" }
# 後面可能接剩餘天數，所以只比對開頭
$lines = @($output -split "`n" | Where-Object { $_.Trim() })
if (-not $lines[-1].StartsWith($notice, [StringComparison]::Ordinal)) { throw "結尾沒有提醒寬限期：`n$output" }
exit 0
