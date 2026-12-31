# 本專案安裝的是舊版：新版下載不符時舊版不變，套用後換成目標版本，還原後回到未安裝（US1-10）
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
    param([string[]]$Arguments = @())
    $lines = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $verify @Arguments)
    if ($LASTEXITCODE -ne 0) { throw "讀回的狀態不符：`n$($lines -join "`n")" }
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

# 換掉腳本開頭的固定值，放在有 VERSION 與 SHA256SUMS 的目錄，共用區段就不比對內容
function New-ScriptCopy {
    param([string]$Name, [hashtable]$Values)
    $text = [IO.File]::ReadAllText($script)
    foreach ($key in $Values.Keys) {
        $pattern = "(?m)^\`$$key = '[^'\n]*'`$"
        if ([regex]::Matches($text, $pattern).Count -ne 1) { throw "7zip.ps1 內找不到唯一的 `$$key" }
        $line = "`$$key = '$($Values[$key])'"
        $text = [regex]::Replace($text, $pattern, $line.Replace('$', '$$'))
    }
    $directory = Join-Path $work $Name
    $null = New-Item -ItemType Directory -Path $directory
    $copy = Join-Path $directory '7zip.ps1'
    [IO.File]::WriteAllText($copy, $text, (New-Object Text.UTF8Encoding $true))
    [IO.File]::WriteAllText((Join-Path $directory 'VERSION'), "0.0.1`n指定`n")
    [IO.File]::WriteAllText((Join-Path $directory 'SHA256SUMS'), '')
    return $copy
}

$before = Get-State
if ($before -notmatch 'file\.version=NotInstalled') { throw "這個系統原本就有 7-Zip：`n$before" }

$old = New-ScriptCopy 'old' @{
    ProductVersion = '25.01'
    PackageUrl     = 'https://github.com/ip7z/7zip/releases/download/25.01/7z2501-x64.msi'
    PackageSha256  = 'e7eb0b7ed5efa4e087b7b17f191797f7af5b7f442d1290c66f3a21777005ef57'
    ProductCode    = '{23170F69-40C1-2702-2501-000001000000}'
}
$null = Invoke-Target $old 'apply' '成功'
$installed = Get-State
if ($installed -notmatch 'file\.version=25\.01') { throw "沒有裝上舊版：`n$installed" }

$reason = Invoke-Target (New-ScriptCopy 'bad' @{ PackageSha256 = '0' * 64 }) 'apply' '失敗'
if ($reason -notmatch '校驗碼不符') { throw "失敗的原因不是校驗碼不符：$reason" }
if ((Get-State) -cne $installed) { throw '校驗碼不符時舊版應該不變' }

$null = Invoke-Target $script 'apply' '成功'
$null = Get-State @('-Expect', 'applied')
$null = Invoke-Target $script 'restore' '成功'
$after = Get-State
if ($after -cne $before) { throw "還原後的狀態與套用前不同：`n$after" }
exit 0
