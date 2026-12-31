# 機器指向無法提供 OpenSSH 的 WSUS：套用失敗、說明原因，系統狀態不變。
# Server 2025 內建 OpenSSH，先移除可能要重開機，而 script 流程不能重開機，所以案例檔排除它
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$stage = $PSScriptRoot
while ($stage -and -not (Test-Path -LiteralPath (Join-Path $stage 'openssh.verify.ps1'))) { $stage = Split-Path -Parent $stage }
if (-not $stage) { throw '找不到 openssh.verify.ps1' }
$script = Join-Path $stage 'openssh.ps1'
$verify = Join-Path $stage 'openssh.verify.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Get-State {
    $lines = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $verify)
    if ($LASTEXITCODE -ne 0) { throw '無法讀回狀態' }
    return $lines -join "`n"
}

$before = Get-State
if ($before -notmatch 'capability\.server=NotInstalled') { throw '這個系統原本就有 OpenSSH Server，不能驗證這個情境' }

$policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$null = New-Item -Path "$policy\AU" -Force
# 本機的 9 埠沒有服務，連線會立即失敗
foreach ($name in 'WUServer', 'WUStatusServer') {
    $null = New-ItemProperty -LiteralPath $policy -Name $name -PropertyType String -Value 'http://127.0.0.1:9' -Force
}
$null = New-ItemProperty -LiteralPath "$policy\AU" -Name 'UseWUServer' -PropertyType DWord -Value 1 -Force
# 讓更新服務下次啟動時重新讀取政策
Stop-Service -Name 'wuauserv' -Force -ErrorAction Stop

$errors = [IO.Path]::GetTempFileName()
$arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script`" apply"
$process = Start-Process -FilePath $powershell -ArgumentList $arguments -PassThru -WindowStyle Hidden -RedirectStandardError $errors
# 保留控制代碼，結束後才讀得到 ExitCode
$null = $process.Handle
$process.WaitForExit()
$message = [IO.File]::ReadAllText($errors, [Text.Encoding]::UTF8)
Remove-Item -LiteralPath $errors
if ($process.ExitCode -ne 1) { throw "結束碼應該是 1，實際是 $($process.ExitCode)：$message" }
if ($message -notmatch 'WSUS') { throw "錯誤沒有說明 WSUS：$message" }
$after = Get-State
if ($after -cne $before) { throw "失敗後的狀態與套用前不同：`n$after" }
exit 0
