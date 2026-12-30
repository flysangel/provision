# 下載整包：指定舊版、換成最新版、舊複本有修改或多出檔案、覆蓋、版本不存在與無法得知最新版
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$batch = Join-Path $stage 'provision.ps1'
$work = Join-Path $env:SystemRoot "Temp\provision-case-$([Guid]::NewGuid().ToString('N'))"
$package = Join-Path $work 'provision-windows'
$null = New-Item -ItemType Directory -Path $work
Set-Location -LiteralPath $work

# 執行腳本並核對結束碼；回傳 stdout 與 stderr
function Invoke-Script {
    param([int]$Code, [string]$File, [string[]]$Arguments = @())
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $File @Arguments 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne $Code) { throw "$File $Arguments 的結束碼應該是 $Code，實際是 ${LASTEXITCODE}：`n$output" }
    return $output
}

function Assert-Text {
    param([string]$Output, [string]$Expected)
    if (-not $Output.Contains($Expected)) { throw "輸出應該包含「$Expected」：`n$Output" }
}

# 整包每個檔案的名稱與雜湊
function Get-PackageHash {
    $lines = @(Get-ChildItem -LiteralPath $package -Recurse -Force -File |
            ForEach-Object { "$($_.Name) $((Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash)" })
    return $lines -join "`n"
}

# 整包的檔案與 stage 的發佈檔案相同，全部腳本都來自同一版
function Assert-Package {
    param([string]$Version, [string]$Source)
    if ([IO.File]::ReadAllText("$package\VERSION") -cne "$Version`n$Source`n") { throw 'VERSION 的內容不正確' }
    $expected = @(Get-ChildItem -LiteralPath $stage -File |
            Where-Object { $_.Name -match '\.(ps1|json)$' -and $_.Name -notlike '*.verify.ps1' } |
            ForEach-Object { $_.Name }) + @('VERSION', 'SHA256SUMS')
    $actual = @(Get-ChildItem -LiteralPath $package -Force | ForEach-Object { $_.Name })
    $difference = @(Compare-Object $expected $actual | ForEach-Object { $_.InputObject })
    if ($difference.Count -gt 0) { throw "整包的檔案不正確：$($difference -join ' ')" }
    foreach ($file in @(Get-ChildItem -LiteralPath $package -Filter '*.ps1')) {
        $old = [IO.File]::ReadAllText($file.FullName).TrimEnd().EndsWith("`n# 0.0.1")
        if ($old -ne ($Version -ceq '0.0.1')) { throw "$($file.Name) 不是 $Version 的內容" }
    }
    $rest = @(Get-ChildItem -LiteralPath $work -Force | Where-Object { $_.Name -cne 'provision-windows' })
    if ($rest.Count -gt 0) { throw "留下其他檔案：$($rest -join ' ')" }
}

Assert-Text (Invoke-Script 0 $batch @('download', '-Version', '0.0.1')) 'provision 版本：0.0.1（指定）'
Assert-Package '0.0.1' '指定'

# 未修改的舊複本直接換新
Assert-Text (Invoke-Script 0 $batch @('download')) 'provision 版本：0.0.2（自動選）'
Assert-Package '0.0.2' '自動選'

# 無法決定或取得版本時，舊複本不變
$before = Get-PackageHash
[void](Invoke-Script 4 $batch @('download', '-Version', '9.9.9'))
if (-not $env:PROVISION_TEST_NO_LATEST_URL) { throw '沒有設定 PROVISION_TEST_NO_LATEST_URL' }
$release = $env:PROVISION_RELEASE_URL
$env:PROVISION_RELEASE_URL = $env:PROVISION_TEST_NO_LATEST_URL
[void](Invoke-Script 4 $batch @('download'))
$env:PROVISION_RELEASE_URL = $release
if ((Get-PackageHash) -cne $before) { throw '下載失敗後舊複本改變' }

# 有修改、缺少或多出檔案時停止並列出，內容不變
[IO.File]::AppendAllText("$package\flags.json", "`n")
[IO.File]::Delete("$package\menu.ps1")
[IO.File]::WriteAllText("$package\notes.txt", 'mine')
$before = Get-PackageHash
$output = Invoke-Script 5 $batch @('download')
foreach ($line in '  修改：flags.json', '  缺少：menu.ps1', '  多出：notes.txt') { Assert-Text $output $line }
if ((Get-PackageHash) -cne $before) { throw '停止後舊複本改變' }

[void](Invoke-Script 0 $batch @('download', '-Force'))
Assert-Package '0.0.2' '自動選'

# 整包沿用自己的版本，不需要連線到發佈站台
$env:PROVISION_RELEASE_URL = 'http://127.0.0.1:9/releases'
$env:PROVISION_RAW_URL = 'http://127.0.0.1:9/raw'
$output = Invoke-Script 0 "$package\provision.ps1" @('apply', '-Only', 'windows-update')
Assert-Text $output 'provision 版本：0.0.2（自動選）'
Assert-Text $output 'windows-update：成功'
exit 0
