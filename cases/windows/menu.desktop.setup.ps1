# 已登入的互動工作階段：選單在時限內以 0 結束，網頁列出這個系統的全部項目與指定的版本，沒有執行任何項目（006 的 US3-3）。
# 網頁含 termwrap 的授權風險、確認方塊與確認後的指令，沒有輸入密碼的欄位（007 的 US3-4）。
# 只檢查網頁的內容；瀏覽器實際顯示的畫面、勾選、確認風險與複製由人工確認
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

# 不依賴 menu.json，另外核對新項目
$isClient = $windows.InstallationType -eq 'Client'
$listed = @('logon-settings', 'accounts', 'hide-shutdown', $(if ($isClient) { 'termwrap' } else { 'rds-host' }))
$absent = if ($isClient) { 'rds-host' } else { 'termwrap' }
foreach ($name in $listed) {
    if ($actual -cnotcontains $name) { throw "網頁沒有列出 $name" }
}
if ($actual -ccontains $absent) { throw "網頁列出不適用這個系統的 $absent" }

# 只有動作與項目的選項，以及唯讀的指令欄，所以沒有可以輸入密碼的欄位
foreach ($match in [regex]::Matches($html, '<input\b[^>]*>')) {
    if ($match.Value -notmatch ' type="(?:radio|checkbox)"') { throw "網頁有其他輸入欄位：$($match.Value)" }
}
foreach ($match in [regex]::Matches($html, '<textarea\b[^>]*>')) {
    if ($match.Value -notmatch ' readonly\b') { throw "網頁有可以輸入的欄位：$($match.Value)" }
}
if (-not $html.Contains('PROVISION_&lt;帳號&gt;_PASSWORD')) { throw '網頁沒有說明帶入密碼的環境變數' }

# 屬性的內容，已還原 HTML 編碼
function Get-PageAttribute {
    param([string]$Name)
    $match = [regex]::Match($html, " $Name=`"([^`"]*)`"")
    if (-not $match.Success) { throw "網頁沒有 $Name" }
    return [Net.WebUtility]::HtmlDecode($match.Groups[1].Value)
}

if ($isClient) {
    $texts = @(
        '<fieldset id="termwrap-risk" hidden>', '授權條款不允許多個使用者同時使用同一台電腦', '防毒軟體可能攔截或移除 TermWrap'
        'termwrap：略過（沒有確認授權風險）'
    )
    foreach ($text in $texts) {
        if (-not $html.Contains($text)) { throw "網頁沒有「$text」" }
    }
    $accept = [regex]::Match($html, '<input\b[^>]* id="termwrap-accept"[^>]*>').Value
    if ($accept -notmatch ' type="checkbox"' -or $accept -match ' checked\b') { throw "確認方塊不正確，或預設已勾選：$accept" }

    $head = Get-PageAttribute 'data-accept-head'
    $tail = Get-PageAttribute 'data-accept-tail'
    if (-not $head.Contains('$env:PROVISION_TERMWRAP_ACCEPT_RISK = ''yes''')) { throw "確認後的指令沒有設定變數：$head" }
    if ($tail -notmatch 'finally\s*\{\s*Remove-Item [^}]*Env:PROVISION_TERMWRAP_ACCEPT_RISK\b') { throw "確認後的指令沒有移除變數：$tail" }
    # 依網頁的組法接成一行，只檢查語法，不執行
    $command = $head + (Get-PageAttribute 'data-head') + "apply -Only 'termwrap'" + (Get-PageAttribute 'data-tail') + $tail
    $tokens = $null
    $problems = $null
    $null = [Management.Automation.Language.Parser]::ParseInput($command, [ref]$tokens, [ref]$problems)
    if (@($problems).Count -gt 0) { throw "確認後的指令語法不正確：$($problems[0].Message)`n$command" }
}

$after = Get-State
if ($after -cne $before) { throw "開啟選單後的狀態不同：`n$after" }
exit 0
