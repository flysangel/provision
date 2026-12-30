# 沒有更動旗標時整批套用：全部項目都執行，openssh 在 windows-update 之前且成功。
# 只取得 provision.ps1 一個檔案執行；7zip、tls 與 openssh 需要連線到上游
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$work = Join-Path $env:SystemRoot "Temp\provision-case-$([Guid]::NewGuid().ToString('N'))"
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

$batch = Join-Path $work 'provision.ps1'
Copy-Item -LiteralPath (Join-Path $stage 'provision.ps1') -Destination $batch
$output = Invoke-Script 0 $batch @('apply')
$lines = @($output -split "`n" | ForEach-Object { $_.Trim() })

$order = @('7zip', 'system-tweaks', 'tls', 'ipv6', 'power', 'openssh', 'windows-update')
$started = @($lines | Where-Object { $_ -like '執行：*' } | ForEach-Object { $_.Substring(3) })
if (($started -join ' ') -cne ($order -join ' ')) { throw "執行順序不正確：$($started -join ' ')`n$output" }
foreach ($name in $order) {
    # 有些項目在某些系統上原本就符合，會是「已經是預期狀態」
    $found = @($lines | Where-Object { $_ -ceq "${name}：成功" -or $_ -ceq "${name}：略過（已經是預期狀態）" })
    if ($found.Count -ne 1) { throw "$name 沒有執行成功：`n$output" }
}
[void](Invoke-Script 0 (Join-Path $stage 'provision.verify.ps1') @('-Expect', 'applied'))
[void](Invoke-Script 0 (Join-Path $stage 'openssh.verify.ps1') @('-Expect', 'applied'))
exit 0
