# 沒有確認風險、下載失敗、校驗碼不符、ServiceDll 已被改過時以 1 停止；系統、檔案與執行中的服務都不變（US3-3、US3-5、SC-006）
# 案例沒有 environment，所以預設就是沒有確認風險
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding $false
$system = [Environment]::SystemDirectory
$target = Join-Path $stage 'termwrap.ps1'
$parameters = 'HKLM:\SYSTEM\CurrentControlSet\Services\TermService\Parameters'
$variable = 'PROVISION_TERMWRAP_ACCEPT_RISK'
$work = Join-Path $env:SystemRoot "Temp\provision-case-$([Guid]::NewGuid().ToString('N'))"

# 用 ProcessStartInfo 設定環境變數：$env: 不能設成空字串，會變成刪除
function Invoke-Script {
    param([string]$Path, [string]$Arguments = '', [hashtable]$Environment = @{})
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $system 'WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Path`" $Arguments"
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $utf8
    $info.StandardErrorEncoding = $utf8
    foreach ($key in $Environment.Keys) { $info.EnvironmentVariables[$key] = [string]$Environment[$key] }
    $process = [Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    return [pscustomobject]@{ Code = $process.ExitCode; Text = $output.Result + $errors.Result }
}

function Get-ServiceDll {
    return [string](Get-Item -LiteralPath $parameters -ErrorAction Stop).GetValue('ServiceDll', '', 'DoNotExpandEnvironmentNames')
}

# 驗證腳本的狀態，加上服務的行程、ServiceDll、termsrv.dll 與本專案目錄內的檔案
function Get-Snapshot {
    $result = Invoke-Script (Join-Path $stage 'termwrap.verify.ps1')
    if ($result.Code -ne 0) { throw "無法讀回狀態：$($result.Text)" }
    $lines = @($result.Text -split '\r?\n' | Where-Object { $_ -like 'state: *' })
    if ($lines.Count -eq 0) { throw '驗證腳本沒有輸出狀態' }
    $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='TermService'" -ErrorAction Stop
    $process = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$($service.ProcessId)" -ErrorAction Stop
    $lines += "service: $($service.State) $($service.ProcessId) $($process.CreationDate.Ticks)"
    $lines += "service-dll: $(Get-ServiceDll)"
    $lines += "termsrv: $((Get-FileHash -LiteralPath (Join-Path $system 'termsrv.dll') -Algorithm SHA256 -ErrorAction Stop).Hash)"
    $directory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision'
    if (Test-Path -LiteralPath $directory) {
        $lines += @(Get-ChildItem -LiteralPath $directory -Recurse -Force -ErrorAction Stop | ForEach-Object { "file: $($_.FullName)" })
    }
    return $lines -join "`n"
}

# Pattern 是輸出必須說明的原因，Forbidden 是不可出現的內容；兩者都是規則運算式
function Assert-Rejected {
    param([string]$Label, [string]$Path, [hashtable]$Environment, [string]$Pattern, [string]$Forbidden = '')
    $before = Get-Snapshot
    $result = Invoke-Script $Path 'apply' $Environment
    if ($result.Code -ne 1) { throw "${Label}：結束碼應該是 1，實際是 $($result.Code)：`n$($result.Text)" }
    if ($result.Text -notmatch $Pattern) { throw "${Label}：沒有說明「$Pattern」：`n$($result.Text)" }
    if ($Forbidden -and $result.Text -match $Forbidden) { throw "${Label}：不應該出現「$Forbidden」：`n$($result.Text)" }
    $after = Get-Snapshot
    if ($after -cne $before) { throw "${Label}：系統或檔案改變，之前：`n$before`n之後：`n$after" }
    $status = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\termwrap', 'Status', '')
    if ($status) { throw "${Label}：留下狀態 $status" }
}

# 替換固定值的複本。目錄有 VERSION 與 SHA256SUMS，且 PROVISION_RUN_DIR 指向它時，腳本不比對自己的內容
function New-Copy {
    param([string]$Name, [string]$Old, [string]$New)
    $text = [IO.File]::ReadAllText($target, $utf8)
    if (-not $text.Contains($Old)) { throw "${Name}：termwrap.ps1 中沒有要替換的 $Old" }
    $text = $text.Replace($Old, $New)
    if ($text.Contains($Old) -or -not $text.Contains($New)) { throw "${Name}：沒有替換成功" }
    $directory = Join-Path $work $Name
    $null = [IO.Directory]::CreateDirectory($directory)
    # 原稿有 BOM，讀取時已去掉，寫入時加回
    [IO.File]::WriteAllText("$directory\termwrap.ps1", $text, (New-Object System.Text.UTF8Encoding $true))
    [IO.File]::WriteAllText("$directory\VERSION", "0.0.0`n指定`n", $utf8)
    [IO.File]::WriteAllText("$directory\SHA256SUMS", '', $utf8)
    return "$directory\termwrap.ps1"
}

# 服務執行中，才看得出它有沒有被重新啟動
[Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Terminal Server', 'fDenyTSConnections', 0, 'DWord')
Start-Service -Name 'TermService' -ErrorAction Stop
(Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(60))

try {
    # 本機的 9 埠沒有服務，連線會立即失敗
    $unreachable = New-Copy 'unreachable' 'https://github.com/llccd/TermWrap/releases/download/v0.7/TermWrap-0.7.zip' 'http://127.0.0.1:9/TermWrap-0.7.zip'
    $mismatch = New-Copy 'mismatch' '096cc075e4d2ebbf2587f19d5e9a3003181e1d3ae44c514e0532ba222f82afc4' ('0' * 64)

    Assert-Rejected '沒有確認風險' $target @{} $variable
    foreach ($value in '', 'no', '1', 'true') { Assert-Rejected "確認的值是「$value」" $target @{ $variable = $value } $variable }
    # 下載一定失敗的複本：沒有確認時不可嘗試下載
    $directory = Split-Path $unreachable
    Assert-Rejected '沒有確認時不下載' $unreachable @{ PROVISION_RUN_DIR = $directory } $variable '下載失敗'
    Assert-Rejected '下載失敗' $unreachable @{ PROVISION_RUN_DIR = $directory; $variable = 'yes' } '下載失敗'
    Assert-Rejected '校驗碼不符' $mismatch @{ PROVISION_RUN_DIR = (Split-Path $mismatch); $variable = 'yes' } '校驗碼不符'

    # 已有其他軟體改過 ServiceDll；只改登錄，不重新啟動服務
    $original = Get-ServiceDll
    $null = Set-ItemProperty -LiteralPath $parameters -Name 'ServiceDll' -Type ExpandString -Value '%SystemRoot%\System32\provision-case.dll' -ErrorAction Stop
    try {
        Assert-Rejected 'ServiceDll 已被改過' $target @{ $variable = 'yes' } 'ServiceDll'
    } finally {
        $null = Set-ItemProperty -LiteralPath $parameters -Name 'ServiceDll' -Type ExpandString -Value $original -ErrorAction Stop
    }
} finally {
    if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work, $true) }
}
exit 0
