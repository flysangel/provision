# 模擬檔案被移除，不是真正的防毒攔截：背景行程在 TermWrap.dll 出現後立即刪除它。
# 套用要以 1 結束並回到套用前的狀態，防毒的設定與排除清單不變（US3-7、SC-007）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$case = 'HKEY_LOCAL_MACHINE\SOFTWARE\provision-case'
$directory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap'
$work = Join-Path $env:SystemRoot "Temp\provision-case-$([Guid]::NewGuid().ToString('N'))"

function Invoke-Script {
    param([string]$Path, [string]$Action = '')
    $ErrorActionPreference = 'Continue'
    $arguments = @(if ($Action) { $Action })
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Path @arguments 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    return [pscustomobject]@{ Code = $LASTEXITCODE; Text = $output }
}

function Assert-RolledBack {
    $status = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\termwrap', 'Status', '')
    if ($status -cne 'restored') { throw "失敗後的狀態應該是 restored，實際是「$status」" }
    $result = Invoke-Script (Join-Path $stage 'termwrap.verify.ps1')
    if ($result.Code -ne 0) { throw "無法讀回狀態：$($result.Text)" }
    $state = @($result.Text -split "`n" | Where-Object { $_ -like 'state: *' }) -join "`n"
    $expected = [string][Microsoft.Win32.Registry]::GetValue($case, 'State', '')
    if ($state -cne $expected) { throw "失敗後的狀態與套用前不同，預期：`n$expected`n實際：`n$state" }
    $hash = (Get-FileHash -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll') -Algorithm SHA256 -ErrorAction Stop).Hash
    if ($hash -ne [string][Microsoft.Win32.Registry]::GetValue($case, 'TermsrvSha256', '')) { throw '磁碟上的 termsrv.dll 不同' }
    if (Test-Path -LiteralPath $directory) { throw '失敗後 TermWrap 的目錄仍存在' }
    if ([string](Get-Service -Name 'TermService' -ErrorAction Stop).Status -ne 'Running') { throw '失敗後遠端桌面服務沒有執行' }
}

# 只讀取 Defender 的設定
function Get-Antivirus {
    $settings = Get-MpPreference -ErrorAction Stop
    return @($settings.DisableRealtimeMonitoring, $settings.ExclusionPath, $settings.ExclusionProcess, $settings.ExclusionExtension |
            ForEach-Object { [string]$_ }) -join '|'
}

$antivirus = Get-Antivirus
$null = [IO.Directory]::CreateDirectory($work)
# 檔案還在寫入時刪除會失敗，所以持續重試；腳本異常結束時，30 分鐘後自行停止
$command = @'
$file = '@@FILE@@'
[IO.File]::WriteAllText('@@WORK@@\ready', '')
$watch = [Diagnostics.Stopwatch]::StartNew()
while ($watch.Elapsed.TotalMinutes -lt 30) {
    if ([IO.File]::Exists($file)) {
        try {
            [IO.File]::Delete($file)
            [IO.File]::WriteAllText('@@WORK@@\deleted', '')
        } catch { }
    }
    [Threading.Thread]::Sleep(1)
}
'@.Replace('@@FILE@@', "$directory\TermWrap.dll").Replace('@@WORK@@', $work)
[IO.File]::WriteAllText("$work\remover.ps1", $command, (New-Object System.Text.UTF8Encoding $true))
$remover = Start-Process -FilePath $powershell -PassThru -WindowStyle Hidden `
    -ArgumentList "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$work\remover.ps1`""
# 保留控制代碼，之後才能確定它已結束
$null = $remover.Handle
try {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while (-not [IO.File]::Exists("$work\ready")) {
        if ($remover.HasExited -or $watch.Elapsed.TotalSeconds -ge 120) { throw '前置不符：刪除檔案的背景行程沒有啟動' }
        Start-Sleep -Milliseconds 200
    }
    $result = Invoke-Script (Join-Path $stage 'termwrap.ps1') 'apply'
    $deleted = [IO.File]::Exists("$work\deleted")
} finally {
    if (-not $remover.HasExited) { Stop-Process -Id $remover.Id -Force -ErrorAction SilentlyContinue }
    $remover.WaitForExit()
    [IO.Directory]::Delete($work, $true)
}
if (-not $deleted) { throw "沒有模擬到檔案被移除，結束碼是 $($result.Code)：`n$($result.Text)" }
if ($result.Code -ne 1) { throw "結束碼應該是 1，實際是 $($result.Code)：`n$($result.Text)" }
if ($result.Text -notmatch '防毒') { throw "沒有說明可能被防毒攔截：`n$($result.Text)" }
Assert-RolledBack
if ((Get-Antivirus) -cne $antivirus) { throw '防毒的設定或排除清單改變' }
exit 0
