# 沒有圖形介面：說明原因、印出可用的整批指令並以 1 結束，沒有執行任何項目（US3-4）。
# 由 SSH 工作階段執行（spec 的「不包含」）；sshd 由實測工具先經序列埠準備
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$temp = [IO.Path]::GetTempPath()
if (-not $env:PROVISION_RELEASE_URL) { throw '沒有設定 PROVISION_RELEASE_URL' }

function Get-State {
    $lines = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage 'menu.verify.ps1'))
    if ($LASTEXITCODE -ne 0) { throw '無法讀回狀態' }
    return $lines -join "`n"
}

$before = Get-State
$output = [IO.Path]::GetTempFileName()
$errors = [IO.Path]::GetTempFileName()
$arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$(Join-Path $stage 'menu.ps1')`" -Version 0.0.1"
$process = Start-Process -FilePath $powershell -ArgumentList $arguments -PassThru -WindowStyle Hidden `
    -RedirectStandardOutput $output -RedirectStandardError $errors
# 保留控制代碼，結束後才讀得到 ExitCode
$null = $process.Handle
if (-not $process.WaitForExit(120000)) { throw '選單沒有在 120 秒內結束' }
$lines = [IO.File]::ReadAllLines($output, [Text.Encoding]::UTF8)
$message = [IO.File]::ReadAllText($errors, [Text.Encoding]::UTF8)
Remove-Item -LiteralPath $output, $errors

if ($process.ExitCode -ne 1) { throw "結束碼應該是 1，實際是 $($process.ExitCode)：$message" }
if (-not $message.Contains('沒有圖形介面')) { throw "錯誤沒有說明原因：$message" }
if ([IO.Directory]::GetFiles($temp, 'provision-menu-*.html').Length -ne 0) { throw '沒有圖形介面時不應該產生網頁' }
$commands = @($lines | Where-Object { $_.Contains('/download/v0.0.1/provision.ps1') -and $_.Contains(' apply -Version 0.0.1;') })
if ($commands.Count -ne 1) { throw "沒有印出固定版本的整批指令：$($lines -join "`n")" }
if ((Get-State) -cne $before) { throw '執行選單後的狀態不同' }

# 實際執行印出的指令，確認下載與參數可用。改成還原沒有套用過的項目，結果是略過，不會改動系統
$command = $commands[0].Replace(' apply ', " restore -Only 'ipv6,power' ")
$result = @(& ([scriptblock]::Create($command)))
if ($LASTEXITCODE -ne 0) { throw "整批指令失敗，結束碼為 ${LASTEXITCODE}：$($result -join "`n")" }
$after = Get-State
if ($after -cne $before) { throw "執行整批指令後的狀態不同：`n$after" }
exit 0
