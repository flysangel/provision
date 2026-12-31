# 校驗碼不符：套用失敗、不安裝、不建立狀態，之後還原略過（Edge）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$stage = Split-Path $PSScriptRoot
$script = Join-Path $stage '7zip.ps1'
$verify = Join-Path $stage '7zip.verify.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$work = Join-Path ([IO.Path]::GetTempPath()) ('7zip-case-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $work

function Get-State {
    $lines = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $verify)
    if ($LASTEXITCODE -ne 0) { throw '無法讀回狀態' }
    return $lines -join "`n"
}

# 執行受測腳本；以結果檔判斷，不受主控台編碼影響
function Invoke-Target {
    param([string]$Path, [string]$Action, [string]$Expected)
    $file = Join-Path $work 'result.json'
    if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    $env:PROVISION_RESULT_FILE = $file
    # 只對含 VERSION 的複本有效；正式的腳本不在這種目錄內
    $env:PROVISION_RUN_DIR = Split-Path $Path
    & $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Path $Action | Out-Host
    $code = $LASTEXITCODE
    $env:PROVISION_RESULT_FILE = $null
    $env:PROVISION_RUN_DIR = $null
    if (-not (Test-Path -LiteralPath $file)) { throw "$Action 沒有結果，結束碼是 $code" }
    $result = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
    $wanted = if ($Expected -eq '失敗') { 1 } else { 0 }
    if ($result.result -cne $Expected -or $code -ne $wanted) {
        throw "$Action 應該是${Expected}，實際是 $($result.result)（$($result.reason)），結束碼是 $code"
    }
    return $result.reason
}

$text = [IO.File]::ReadAllText($script)
$pattern = "(?m)^\`$PackageSha256 = '[0-9a-f]{64}'`$"
if ([regex]::Matches($text, $pattern).Count -ne 1) { throw '7zip.ps1 內找不到唯一的 $PackageSha256' }
$text = [regex]::Replace($text, $pattern, "`$`$PackageSha256 = '$('0' * 64)'")
# 放在有 VERSION 與 SHA256SUMS 的目錄，共用區段就不比對內容
$copy = Join-Path $work '7zip.ps1'
[IO.File]::WriteAllText($copy, $text, (New-Object Text.UTF8Encoding $true))
[IO.File]::WriteAllText((Join-Path $work 'VERSION'), "0.0.1`n指定`n")
[IO.File]::WriteAllText((Join-Path $work 'SHA256SUMS'), '')

$before = Get-State
if ($before -notmatch 'file\.version=NotInstalled') { throw "這個系統原本就有 7-Zip：`n$before" }
$reason = Invoke-Target $copy 'apply' '失敗'
if ($reason -notmatch '校驗碼不符') { throw "失敗的原因不是校驗碼不符：$reason" }
if ((Get-State) -cne $before) { throw '校驗碼不符時狀態應該不變' }
if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\provision\7zip') { throw '校驗碼不符時不應該建立狀態' }
$null = Invoke-Target $script 'restore' '略過'
if ((Get-State) -cne $before) { throw '略過還原後狀態應該不變' }
exit 0
