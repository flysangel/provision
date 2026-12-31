# 還原途中前景被中斷，還原仍要完成並清理（Edge：經 SSH 還原 OpenSSH）。
# 乾淨的 VM 一開始不能以 SSH 登入，所以在還原開始後強制結束前景行程，代替連線中斷；沒有真的經過 SSH
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$stage = $PSScriptRoot
while ($stage -and -not (Test-Path -LiteralPath (Join-Path $stage 'openssh.verify.ps1'))) { $stage = Split-Path -Parent $stage }
if (-not $stage) { throw '找不到 openssh.verify.ps1' }
$script = Join-Path $stage 'openssh.ps1'
$verify = Join-Path $stage 'openssh.verify.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$taskName = 'provision-openssh-restore'
$directory = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'provision\state\openssh.restore'

# script 流程不能重開機，等待重開機完成的移除視為已移除
function Get-State {
    $lines = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $verify)
    if ($LASTEXITCODE -ne 0) { throw '無法讀回狀態' }
    return ($lines -replace '=UninstallPending$', '=NotInstalled') -join "`n"
}

$before = Get-State
& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script apply
if ($LASTEXITCODE -ne 0) { throw '套用失敗' }
if ((Get-State) -ceq $before) { throw '套用後狀態沒有改變' }

$arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script`" restore"
$foreground = Start-Process -FilePath $powershell -ArgumentList $arguments -PassThru -WindowStyle Hidden
# 保留控制代碼，結束後才讀得到 ExitCode
$null = $foreground.Handle
$running = $false
for ($i = 0; $i -lt 1500 -and -not $running -and -not $foreground.HasExited; $i++) {
    $task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
    $running = $null -ne $task -and [string]$task.State -eq 'Running'
    if (-not $running) { Start-Sleep -Milliseconds 200 }
}
if (-not $running) { throw '沒有看到還原的排程工作開始執行' }
if ($foreground.HasExited) { throw '前景在中斷之前就結束，沒有驗證到中斷的情形' }
Stop-Process -Id $foreground.Id -Force -ErrorAction Stop

$done = $false
for ($i = 0; $i -lt 3600 -and -not $done; $i++) {
    Start-Sleep -Seconds 1
    $task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
    $done = $null -eq $task -and -not (Test-Path -LiteralPath $directory)
}
if (-not $done) { throw '排程工作或它的目錄沒有清理' }
$status = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\provision\openssh').Status
if ($status -cne 'restored') { throw "還原沒有完成，狀態是 $status" }
$after = Get-State
if ($after -cne $before) { throw "還原後的狀態與套用前不同：`n$after" }
exit 0
