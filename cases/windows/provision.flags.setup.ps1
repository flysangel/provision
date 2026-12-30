# 旗標關閉的項目不執行、失敗的項目不影響其他項目：分別以整批套用、整批還原與 -Only 驗證。
# 關閉需要下載軟體的三項；ipv6 換成一定失敗的替身，它的前後都有其他項目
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

# 結尾的結果清單：內容與順序都要相同
function Assert-Summary {
    param([string]$Output, [string[]]$Expected)
    $names = @($Expected | ForEach-Object { ($_ -split '：')[0] })
    $actual = @($Output -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $names -ccontains ($_ -split '：')[0] })
    if (($actual -join "`n") -cne ($Expected -join "`n")) {
        throw "結果清單應該是：`n$($Expected -join "`n")`n實際的輸出：`n$Output"
    }
}

# 沒有列出的項目必須沒有狀態
function Assert-Status {
    param([hashtable]$Expected)
    foreach ($name in $order) {
        $key = Get-Item -LiteralPath "HKLM:\SOFTWARE\provision\$name" -ErrorAction SilentlyContinue
        $actual = if ($null -ne $key) { [string]$key.GetValue('Status') } else { '' }
        if ($actual -cne [string]$Expected[$name]) { throw "$name 的狀態應該是「$($Expected[$name])」，實際是「$actual」" }
    }
}

[void](Invoke-Script 0 (Join-Path $stage 'provision.ps1') @('download'))
$package = Join-Path $work 'provision-windows'
$batch = Join-Path $package 'provision.ps1'
$order = @('7zip', 'system-tweaks', 'tls', 'ipv6', 'power', 'openssh', 'windows-update')
$closed = @('7zip', 'tls', 'openssh')
$flags = [ordered]@{}
foreach ($name in $order) { $flags[$name] = $closed -notcontains $name }
[IO.File]::WriteAllText("$package\flags.json", (ConvertTo-Json $flags))
[IO.File]::WriteAllText("$package\ipv6.ps1", "param([string]`$Action)`nexit 1`n")
$broken = 'ipv6：失敗（沒有回報結果，結束碼為 1）'

$summary = @(
    '7zip：略過（旗標關閉）', 'system-tweaks：成功', 'tls：略過（旗標關閉）', $broken
    'power：成功', 'openssh：略過（旗標關閉）', 'windows-update：成功'
)
Assert-Summary (Invoke-Script 1 $batch @('apply')) $summary
Assert-Status @{ 'system-tweaks' = 'applied'; 'power' = 'applied'; 'windows-update' = 'applied' }

[Array]::Reverse($summary)
Assert-Summary (Invoke-Script 1 $batch @('restore')) $summary
$restored = @{ 'system-tweaks' = 'restored'; 'power' = 'restored'; 'windows-update' = 'restored' }
Assert-Status $restored

# 不認得的項目是用法錯誤，不執行任何項目
[void](Invoke-Script 2 $batch @('apply', '-Only', 'power,unknown'))
Assert-Status $restored

# -Only 不看旗標，順序仍依選單
$flags['power'] = $false
[IO.File]::WriteAllText("$package\flags.json", (ConvertTo-Json $flags))
$summary = @($broken, 'power：成功', 'windows-update：成功')
Assert-Summary (Invoke-Script 1 $batch @('apply', '-Only', 'windows-update,power,ipv6')) $summary
Assert-Status @{ 'system-tweaks' = 'restored'; 'power' = 'applied'; 'windows-update' = 'applied' }
[Array]::Reverse($summary)
Assert-Summary (Invoke-Script 1 $batch @('restore', '-Only', 'windows-update,power,ipv6')) $summary
Assert-Status $restored
exit 0
