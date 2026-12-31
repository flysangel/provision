# 沒有更動旗標時整批套用：旗標開啟的項目依序執行且成功，沒有安裝 termwrap 與 rds-host（US3-1、FR-016）；
# 預設密碼的提醒是 stdout 的最後內容（FR-003）。再以 -Only 還原其中三項（US1-12），並帶入密碼套用 accounts。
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

# 執行腳本並核對結束碼；分開回傳 stdout（Output）與 stderr（Error）。Environment 只用來帶入密碼，輸出不可含有它的值
function Invoke-Script {
    param([int]$Code, [string]$File, [string[]]$Arguments = @(), [hashtable]$Environment = @{})
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $powershell
    $info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$File`" $($Arguments -join ' ')"
    $info.WorkingDirectory = $work
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.StandardErrorEncoding = [Text.Encoding]::UTF8
    foreach ($name in $Environment.Keys) { $info.EnvironmentVariables[$name] = [string]$Environment[$name] }
    $process = [Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    $result = [pscustomobject]@{ Output = $output.Result; Error = $errors.Result }
    $text = $result.Output + $result.Error
    foreach ($value in $Environment.Values) {
        if ($text.Contains([string]$value)) { throw "$File $Arguments 的輸出含有密碼" }
    }
    if ($process.ExitCode -ne $Code) { throw "$File $Arguments 的結束碼應該是 $Code，實際是 $($process.ExitCode)：`n$text" }
    return $result
}

# 不含空白行
function Get-Line {
    param([string]$Text)
    $Text -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

# stdout 的最後幾行必須完全相同
function Assert-End {
    param([string]$Output, [string[]]$Expected)
    $actual = @(Get-Line $Output | Select-Object -Last $Expected.Count)
    if (($actual -join "`n") -cne ($Expected -join "`n")) {
        throw "stdout 的結尾應該是：`n$($Expected -join "`n")`n實際的 stdout：`n$Output"
    }
}

# termwrap 與 rds-host 會改變的狀態。accounts 會開啟遠端桌面並啟動服務，所以不比較這兩項
function Get-MultiSessionState {
    $lines = foreach ($name in 'termwrap', 'rds-host') {
        foreach ($line in @(Get-Line (Invoke-Script 0 (Join-Path $stage "$name.verify.ps1")).Output)) {
            if ($line -like 'state: *' -and $line -notmatch '\Astate: (?:rdp\.deny|service\.status)=') { "$name $line" }
        }
    }
    return @($lines) -join "`n"
}

$notice = '提醒：帳號 bigred 使用公開的預設密碼，請立即更改'
$order = @(
    '7zip', 'system-tweaks', 'tls', 'ipv6', 'power', 'openssh', 'windows-update', 'logon-settings', 'accounts', 'hide-shutdown'
)
$closed = @('termwrap', 'rds-host')
$before = Get-MultiSessionState
if (-not $before) { throw '驗證腳本沒有輸出狀態' }

$batch = Join-Path $work 'provision.ps1'
Copy-Item -LiteralPath (Join-Path $stage 'provision.ps1') -Destination $batch
$output = (Invoke-Script 0 $batch @('apply')).Output
$lines = @(Get-Line $output)

$started = @($lines | Where-Object { $_ -like '執行：*' } | ForEach-Object { $_.Substring(3) })
if (($started -join ' ') -cne ($order -join ' ')) { throw "執行順序不正確：$($started -join ' ')`n$output" }
Assert-End $output @('成功：整批套用完成', $notice)
if (@($lines | Where-Object { $_ -ceq $notice }).Count -ne 1) { throw "提醒應該只有一次：`n$output" }

# 結果清單緊接在上面兩行之前
$names = $order + $closed
$summary = @($lines | Select-Object -Last ($names.Count + 2) | Select-Object -First $names.Count)
for ($i = 0; $i -lt $names.Count; $i++) {
    $name = $names[$i]
    $allowed = if ($closed -ccontains $name) {
        @("${name}：略過（旗標關閉）")
    } else {
        # 有些項目在某些系統上原本就符合，會是「已經是預期狀態」
        @("${name}：成功", "${name}：略過（已經是預期狀態）")
    }
    if ($allowed -cnotcontains $summary[$i]) { throw "結果清單的 $name 不正確：`n$output" }
}

[void](Invoke-Script 0 (Join-Path $stage 'provision.verify.ps1') @('-Expect', 'applied'))
foreach ($name in 'openssh', 'logon-settings', 'accounts', 'hide-shutdown') {
    [void](Invoke-Script 0 (Join-Path $stage "$name.verify.ps1") @('-Expect', 'applied'))
}
$after = Get-MultiSessionState
if ($after -cne $before) { throw "整批套用改變了多人遠端桌面的狀態，套用前：`n$before`n套用後：`n$after" }

# 只還原勾選的項目；順序與套用相反，還原時沒有提醒
$output = (Invoke-Script 0 $batch @('restore', '-Only', 'logon-settings,accounts,hide-shutdown')).Output
Assert-End $output @('hide-shutdown：成功', 'accounts：成功', 'logon-settings：成功', '成功：整批還原完成')
foreach ($name in $order) {
    $expected = if (@('logon-settings', 'accounts', 'hide-shutdown') -ccontains $name) { 'restored' } else { 'applied' }
    $status = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\provision\$name").Status
    if ($status -cne $expected) { throw "$name 的狀態應該是 ${expected}，實際是 $status" }
}
if (@(Get-LocalUser | Where-Object { $_.Name -eq 'bigred' }).Count -ne 0) { throw '還原後仍有 bigred' }

# 帶入非預設的密碼：Invoke-Script 確認兩種輸出都不含它，結尾也沒有提醒
$password = "Aa1-$([Guid]::NewGuid().ToString('N'))"
$output = (Invoke-Script 0 $batch @('apply', '-Only', 'accounts') @{ PROVISION_BIGRED_PASSWORD = $password }).Output
Assert-End $output @('accounts：成功', '成功：整批套用完成')
exit 0
