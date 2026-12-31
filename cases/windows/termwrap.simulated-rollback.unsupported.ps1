# 模擬不支援的內部版本，不是真正的不支援版本：把腳本複本用來判斷生效的固定位元組換成不會出現的內容，
# 所以 TermWrap 實際上有載入，但腳本找不到它的修改。套用要以 1 結束並回到套用前的狀態（US3-6、SC-007）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$utf8 = New-Object System.Text.UTF8Encoding $false
$case = 'HKEY_LOCAL_MACHINE\SOFTWARE\provision-case'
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
    if (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap')) { throw '失敗後 TermWrap 的目錄仍存在' }
    if ([string](Get-Service -Name 'TermService' -ErrorAction Stop).Status -ne 'Running') { throw '失敗後遠端桌面服務沒有執行' }
}

$text = [IO.File]::ReadAllText((Join-Path $stage 'termwrap.ps1'), $utf8)
foreach ($pattern in @(
        'B8 00 01 00 00 89 81 38 06 00 00 90'
        'B8 00 01 00 00 89 87 38 06 00 00 90'
        'BF 00 01 00 00 89 B9 38 06 00 00 90 90 90'
        'C7 87 38 06 00 00 00 01 00 00 EB'
    )) {
    if (-not $text.Contains("'$pattern'")) { throw "termwrap.ps1 中沒有要替換的 $pattern" }
    $text = $text.Replace("'$pattern'", "'DE AD BE EF DE AD BE EF DE AD BE EF'")
    if ($text.Contains($pattern)) { throw "$pattern 沒有全部替換" }
}

# 目錄有 VERSION 與 SHA256SUMS，且 PROVISION_RUN_DIR 指向它時，腳本不比對自己的內容
$null = [IO.Directory]::CreateDirectory($work)
try {
    # 原稿有 BOM，讀取時已去掉，寫入時加回
    [IO.File]::WriteAllText("$work\termwrap.ps1", $text, (New-Object System.Text.UTF8Encoding $true))
    [IO.File]::WriteAllText("$work\VERSION", "0.0.0`n指定`n", $utf8)
    [IO.File]::WriteAllText("$work\SHA256SUMS", '', $utf8)
    $env:PROVISION_RUN_DIR = $work
    try {
        $result = Invoke-Script "$work\termwrap.ps1" 'apply'
    } finally {
        Remove-Item -LiteralPath 'Env:PROVISION_RUN_DIR'
    }
} finally {
    [IO.Directory]::Delete($work, $true)
}
if ($result.Code -ne 1) { throw "結束碼應該是 1，實際是 $($result.Code)：`n$($result.Text)" }
if ($result.Text -notmatch '不支援') { throw "沒有說明可能不支援目前的 Windows：`n$($result.Text)" }
Assert-RolledBack
exit 0
