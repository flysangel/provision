# 旗標關閉的項目不執行、失敗的項目不影響其他項目：分別以整批套用、整批還原與 -Only 驗證。
# 有項目失敗時，預設密碼的提醒仍在最後（FR-003）；帳號、登入設定與隱藏關機選項由整批還原回到套用前（US1-12）。
# 關閉需要下載軟體的三項，termwrap 與 rds-host 維持關閉；ipv6 換成一定失敗的替身，它的前後都有其他項目
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$work = Join-Path $env:SystemRoot "Temp\provision-case-$([Guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $work
Set-Location -LiteralPath $work

# 執行腳本並核對結束碼；分開回傳 stdout（Output）與 stderr（Error）
function Invoke-Script {
    param([int]$Code, [string]$File, [string[]]$Arguments = @())
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $powershell
    $info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$File`" $($Arguments -join ' ')"
    $info.WorkingDirectory = $work
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $result = [pscustomobject]@{ Output = $output.Result; Error = $errors.Result }
    if ($process.ExitCode -ne $Code) {
        throw "$File $Arguments 的結束碼應該是 $Code，實際是 $($process.ExitCode)：`n$($result.Output)$($result.Error)"
    }
    return $result
}

# stdout 與 stderr 寫入同一個檔案，才能核對兩者的先後。路徑與參數都沒有空白
function Invoke-Merged {
    param([int]$Code, [string]$File, [string[]]$Arguments)
    $log = Join-Path $work 'merged.txt'
    $command = "$powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $File $($Arguments -join ' ') > $log 2>&1"
    & (Join-Path ([Environment]::SystemDirectory) 'cmd.exe') /d /c $command
    $actual = $LASTEXITCODE
    $output = [IO.File]::ReadAllText($log, [Text.Encoding]::UTF8)
    if ($actual -ne $Code) { throw "$File $Arguments 的結束碼應該是 $Code，實際是 ${actual}：`n$output" }
    return $output
}

# 最後幾行必須完全相同，不看空白行
function Assert-End {
    param([string]$Output, [string[]]$Expected)
    $actual = @($Output -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Last $Expected.Count)
    if (($actual -join "`n") -cne ($Expected -join "`n")) {
        throw "結尾應該是：`n$($Expected -join "`n")`n實際的輸出：`n$Output"
    }
}

# 三個新項目實際的設定
function Get-ItemState {
    $lines = foreach ($name in 'logon-settings', 'accounts', 'hide-shutdown') {
        (Invoke-Script 0 (Join-Path $stage "$name.verify.ps1")).Output
    }
    return @($lines) -join "`n"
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
$order = @(
    '7zip', 'system-tweaks', 'tls', 'ipv6', 'power', 'openssh', 'windows-update'
    'logon-settings', 'accounts', 'hide-shutdown', 'termwrap', 'rds-host'
)
$closed = @('7zip', 'tls', 'openssh', 'termwrap', 'rds-host')
$notice = '提醒：帳號 bigred 使用公開的預設密碼，請立即更改'
$before = Get-ItemState
$flags = [ordered]@{}
foreach ($name in $order) { $flags[$name] = $closed -notcontains $name }
[IO.File]::WriteAllText("$package\flags.json", (ConvertTo-Json $flags))
[IO.File]::WriteAllText("$package\ipv6.ps1", "param([string]`$Action)`nexit 1`n")
$broken = 'ipv6：失敗（沒有回報結果，結束碼為 1）'

# termwrap 與 rds-host 各有一個不適用目前的系統，理由仍是旗標關閉
$summary = @(
    '7zip：略過（旗標關閉）', 'system-tweaks：成功', 'tls：略過（旗標關閉）', $broken
    'power：成功', 'openssh：略過（旗標關閉）', 'windows-update：成功'
    'logon-settings：成功', 'accounts：成功', 'hide-shutdown：成功'
    'termwrap：略過（旗標關閉）', 'rds-host：略過（旗標關閉）'
)
$result = Invoke-Script 1 $batch @('apply')
Assert-Summary $result.Output $summary
Assert-End $result.Output @($summary[-1], $notice)
Assert-End $result.Error @('錯誤：1 個項目失敗')
$opened = @('system-tweaks', 'power', 'windows-update', 'logon-settings', 'accounts', 'hide-shutdown')
$applied = @{}
$restored = @{}
foreach ($name in $opened) {
    $applied[$name] = 'applied'
    $restored[$name] = 'restored'
}
Assert-Status $applied

[Array]::Reverse($summary)
$result = Invoke-Script 1 $batch @('restore')
Assert-Summary $result.Output $summary
# 還原時沒有提醒
Assert-End $result.Output @($summary[-1])
Assert-Status $restored
$after = Get-ItemState
if ($after -cne $before) { throw "整批還原後的設定與套用前不同，套用前：`n$before`n還原後：`n$after" }

# 不認得的項目是用法錯誤，不執行任何項目
[void](Invoke-Script 2 $batch @('apply', '-Only', 'power,unknown'))
Assert-Status $restored

# -Only 不看旗標，順序仍依選單；提醒在錯誤之後
$flags['power'] = $false
[IO.File]::WriteAllText("$package\flags.json", (ConvertTo-Json $flags))
$only = 'accounts,windows-update,power,ipv6'
$summary = @($broken, 'power：成功', 'windows-update：成功', 'accounts：成功')
$output = Invoke-Merged 1 $batch @('apply', '-Only', $only)
Assert-Summary $output $summary
Assert-End $output @('accounts：成功', '錯誤：1 個項目失敗', $notice)
$applied = $restored.Clone()
foreach ($name in 'power', 'windows-update', 'accounts') { $applied[$name] = 'applied' }
Assert-Status $applied
[Array]::Reverse($summary)
Assert-Summary (Invoke-Script 1 $batch @('restore', '-Only', $only)).Output $summary
Assert-Status $restored
exit 0
