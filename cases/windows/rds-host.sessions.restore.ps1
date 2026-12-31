# 依整批還原的順序，先還原角色、再還原帳號並關閉遠端桌面；重開機後的結果由 closed 步驟確認
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

# 登出後設定檔可能較晚才卸載；仍載入時不能刪除帳號
$sids = @(Get-LocalUser | Where-Object { @('alice', 'bob', 'carol') -contains $_.Name } | ForEach-Object { $_.SID.Value })
if ($sids.Count -ne 3) { throw '前置不符：三個帳號不齊全' }
$watch = [Diagnostics.Stopwatch]::StartNew()
while (@([Microsoft.Win32.Registry]::Users.GetSubKeyNames() | Where-Object { $sids -contains $_ }).Count -gt 0) {
    if ($watch.Elapsed.TotalSeconds -ge 120) { throw '登出後使用者設定檔沒有卸載' }
    Start-Sleep -Seconds 2
}

foreach ($name in 'rds-host.ps1', 'accounts.ps1') {
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $name) restore 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -ne 0) { throw "$name 還原的結束碼是 ${code}：`n$output" }
}
exit 0
