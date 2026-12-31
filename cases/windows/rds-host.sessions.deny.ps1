# 只帶入「不允許」同一使用者有多個工作階段；授權設定是否不變由 settings 步驟確認（US3-14）。
# 之後不重開機就連線：只改這項設定時應該立即生效
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$script = Join-Path (Split-Path $PSScriptRoot) 'rds-host.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-RdsHost {
    $ErrorActionPreference = 'Continue'
    $env:PROVISION_RDS_MULTIPLE_SESSIONS = 'deny'
    try {
        $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script apply 2>&1 |
                ForEach-Object { [string]$_ }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        Remove-Item -LiteralPath 'Env:PROVISION_RDS_MULTIPLE_SESSIONS'
    }
    if ($code -ne 0) { throw "套用的結束碼是 ${code}：`n$output" }
    return $output
}

$output = Invoke-RdsHost
if ($output -notmatch '(?m)^成功：') { throw "沒有回報成功：`n$output" }
if ($output -match '(?m)^提醒：') { throw "已有授權伺服器，不應該提醒：`n$output" }
$key = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$single = [string][Microsoft.Win32.Registry]::GetValue($key, 'fSingleSessionPerUser', '')
if ($single -ne '1') { throw "帶入 deny 後 fSingleSessionPerUser 應該是 1，實際是 '$single'" }
exit 0
