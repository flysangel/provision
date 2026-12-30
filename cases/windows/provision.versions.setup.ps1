# 版本規則，單支腳本與整批入口都要符合：版本不存在、無法得知最新版、指定舊版、自動選。
# 使用 windows-update，因為它不需要下載其他軟體。舊版的內容確實來自該版，由 download 案例逐檔確認
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$single = Join-Path $stage 'windows-update.ps1'
$batch = Join-Path $stage 'provision.ps1'
$verify = Join-Path $stage 'windows-update.verify.ps1'
$stateKey = 'HKLM:\SOFTWARE\provision'

# 執行腳本並核對結束碼；回傳 stdout 與 stderr
function Invoke-Script {
    param([int]$Code, [string]$File, [string[]]$Arguments = @())
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $File @Arguments 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne $Code) { throw "$File $Arguments 的結束碼應該是 $Code，實際是 ${LASTEXITCODE}：`n$output" }
    return $output
}

# 版本行只有一行，且內容正確
function Assert-Version {
    param([string]$Output, [string]$Expected)
    $lines = @($Output -split "`n" | Where-Object { $_ -like 'provision 版本：*' })
    if ($lines.Count -ne 1 -or $lines[0].Trim() -cne "provision 版本：$Expected") { throw "版本行應該是 ${Expected}：`n$Output" }
}

function Assert-Item {
    param([string]$Status, [string]$Version)
    $item = Get-ItemProperty -LiteralPath "$stateKey\windows-update"
    if ($item.Status -cne $Status) { throw "狀態應該是 ${Status}，實際是 $($item.Status)" }
    if ($item.Version -cne $Version) { throw "套用的版本應該是 ${Version}，實際是 $($item.Version)" }
}

$before = Invoke-Script 0 $verify
$only = @('apply', '-Only', 'windows-update')

# 無法決定或取得版本時以 4 停止，不改用其他版本，也不改動系統
[void](Invoke-Script 4 $single @('apply', '-Version', '9.9.9'))
[void](Invoke-Script 4 $batch ($only + @('-Version', '9.9.9')))
if (-not $env:PROVISION_TEST_NO_LATEST_URL) { throw '沒有設定 PROVISION_TEST_NO_LATEST_URL' }
$release = $env:PROVISION_RELEASE_URL
$env:PROVISION_RELEASE_URL = $env:PROVISION_TEST_NO_LATEST_URL
[void](Invoke-Script 4 $single @('apply'))
[void](Invoke-Script 4 $batch $only)
$env:PROVISION_RELEASE_URL = $release
if (Test-Path -LiteralPath $stateKey) { throw '失敗後不應該有狀態' }
if ((Invoke-Script 0 $verify) -cne $before) { throw '失敗後的設定與執行前不同' }

Assert-Version (Invoke-Script 0 $single @('apply', '-Version', '0.0.1')) '0.0.1（指定）'
Assert-Item 'applied' '0.0.1'
Assert-Version (Invoke-Script 0 $single @('restore')) '0.0.2（自動選）'
Assert-Version (Invoke-Script 0 $single @('apply')) '0.0.2（自動選）'
Assert-Item 'applied' '0.0.2'
[void](Invoke-Script 0 $single @('restore'))

Assert-Version (Invoke-Script 0 $batch ($only + @('-Version', 'v0.0.1'))) '0.0.1（指定）'
Assert-Item 'applied' '0.0.1'
[void](Invoke-Script 0 $batch @('restore', '-Only', 'windows-update'))
Assert-Version (Invoke-Script 0 $batch $only) '0.0.2（自動選）'
Assert-Item 'applied' '0.0.2'
exit 0
