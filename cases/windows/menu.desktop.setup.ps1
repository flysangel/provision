# 已登入的互動工作階段：選單在時限內以 0 結束，網頁列出這個系統的全部項目與指定的版本，沒有執行任何項目（US3-3）。
# 不檢查瀏覽器實際顯示的畫面、勾選與複製，這些由人工確認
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

function Get-Page {
    [IO.Directory]::GetFiles($temp, 'provision-menu-*.html')
}

# 剛登入時桌面可能還沒有就緒
$session = [Diagnostics.Process]::GetCurrentProcess().SessionId
if ($session -eq 0) { throw '前置腳本不在互動工作階段執行' }
for ($i = 0; $i -lt 120; $i++) {
    if (@([Diagnostics.Process]::GetProcessesByName('explorer') | Where-Object { $_.SessionId -eq $session }).Count -gt 0) { break }
    Start-Sleep -Seconds 1
}

$before = Get-State
$known = @(Get-Page)
$output = [IO.Path]::GetTempFileName()
$errors = [IO.Path]::GetTempFileName()
# 指定較舊的版本，才能確認指令固定在選單這趟的版本
$arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$(Join-Path $stage 'menu.ps1')`" -Version 0.0.1"
$process = Start-Process -FilePath $powershell -ArgumentList $arguments -PassThru -WindowStyle Hidden `
    -RedirectStandardOutput $output -RedirectStandardError $errors
# 保留控制代碼，結束後才讀得到 ExitCode
$null = $process.Handle
if (-not $process.WaitForExit(120000)) { throw '選單沒有在 120 秒內結束' }
# 瀏覽器可能還在使用這兩個檔案，所以不刪除；VM 用完即丟
if ($process.ExitCode -ne 0) { throw "結束碼應該是 0，實際是 $($process.ExitCode)：$(Get-Content -LiteralPath $errors -Raw -Encoding UTF8)" }

$pages = @(Get-Page | Where-Object { $known -notcontains $_ })
if ($pages.Count -ne 1) { throw "應該產生一個網頁，實際是 $($pages.Count) 個" }
$html = [IO.File]::ReadAllText($pages[0], [Text.Encoding]::UTF8)

$windows = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$platform = switch ("$($windows.InstallationType) $($windows.CurrentBuildNumber)") {
    'Server 20348' { 'windows-server-2022' }
    'Server 26100' { 'windows-server-2025' }
    'Client 19045' { 'windows-10-22h2' }
    'Client 26100' { 'windows-11-24h2' }
    default { throw "不認得的系統：$_" }
}
$menu = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $stage 'menu.json'), [Text.Encoding]::UTF8))
$expected = @(@($menu) | Where-Object { $_.platforms -contains $platform } | ForEach-Object { $_.name })
$actual = @([regex]::Matches($html, 'name="item" value="([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
if ($expected.Count -eq 0 -or ($actual -join ',') -cne ($expected -join ',')) {
    throw "網頁的項目應該是 $($expected -join ',')，實際是 $($actual -join ',')"
}
foreach ($text in '/download/v0.0.1/provision.ps1', ' -Version 0.0.1;') {
    if (-not $html.Contains($text)) { throw "網頁的指令沒有 $text" }
}

$after = Get-State
if ($after -cne $before) { throw "開啟選單後的狀態不同：`n$after" }
exit 0
