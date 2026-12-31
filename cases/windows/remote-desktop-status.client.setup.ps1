# 用戶端的狀態檢查：依序是沒有安裝、已安裝、檔案遺失、有一項無法讀取；每次執行前後的狀態相同（US3-18、FR-013）。
# 在同一台 VM 依序進行，只需要安裝一次 TermWrap；授權風險的確認由案例的 environment 帶入
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding $false

function Invoke-Script {
    param([string]$Name, [string]$Arguments = '')
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$(Join-Path $stage $Name)`" $Arguments"
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $utf8
    $info.StandardErrorEncoding = $utf8
    $process = [Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    return [pscustomobject]@{ Code = $process.ExitCode; Output = $output.Result; Error = $errors.Result }
}

function Get-State {
    $result = Invoke-Script 'remote-desktop-status.verify.ps1'
    if ($result.Code -ne 0) { throw "無法讀回狀態：$($result.Output)$($result.Error)" }
    $lines = @($result.Output -split '\r?\n' | Where-Object { $_ -like 'state: *' })
    if ($lines.Count -eq 0) { throw '驗證腳本沒有輸出狀態' }
    return $lines -join "`n"
}

# 核對結束碼與每一行；Expected 可用萬用字元 *，只用於契約沒有固定的原因。回傳執行的結果
function Assert-Status {
    param([string]$Label, [string[]]$Expected, [int]$Code = 0)
    $result = Invoke-Script 'remote-desktop-status.ps1'
    $text = "$($result.Output)$($result.Error)"
    if ($result.Code -ne $Code) { throw "${Label}：結束碼應該是 $Code，實際是 $($result.Code)：`n$text" }
    $lines = @($result.Output -split '\r?\n' | Where-Object { $_ -and -not $_.StartsWith('provision 版本：') })
    if ($lines.Count -ne $Expected.Count) { throw "${Label}：應該有 $($Expected.Count) 項：`n$text" }
    for ($index = 0; $index -lt $lines.Count; $index++) {
        if ($lines[$index] -cnotlike $Expected[$index]) { throw "${Label}：預期「$($Expected[$index])」：`n$text" }
    }
    return $result
}

function Assert-Unchanged {
    param([string]$Label, [string]$Before)
    $after = Get-State
    if ($after -cne $Before) { throw "${Label}：執行狀態檢查後的狀態不同：`n$Before`n實際：`n$after" }
}

$before = Get-State
# 乾淨的系統沒有開啟遠端桌面；服務可能由系統自行啟動，所以依實際狀態核對
$service = if ((Get-Service -Name 'TermService').Status -eq 'Running') { '執行中' } else { '已停止' }
$null = Assert-Status '沒有安裝' @(
    "遠端桌面服務：$service"
    '遠端桌面：已關閉'
    'TermWrap 安裝：否'
    'TermWrap 檔案：沒有安裝'
    'TermWrap 生效：否（*）'
)
Assert-Unchanged '沒有安裝' $before

$applied = Invoke-Script 'termwrap.ps1' 'apply'
if ($applied.Code -ne 0) { throw "無法安裝 TermWrap，結束碼是 $($applied.Code)：`n$($applied.Output)$($applied.Error)" }
$before = Get-State
$null = Assert-Status '已安裝' @(
    '遠端桌面服務：執行中'
    '遠端桌面：已開啟'
    'TermWrap 安裝：是'
    'TermWrap 檔案：完整'
    'TermWrap 生效：是'
)
Assert-Unchanged '已安裝' $before

# 服務載入 DLL 時不能刪除；停止後行程可能稍晚才結束
Stop-Service -Name 'TermService' -Force -ErrorAction Stop
$library = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap\TermWrap.dll'
$end = [DateTime]::UtcNow.AddSeconds(60)
while ([IO.File]::Exists($library)) {
    try {
        [IO.File]::Delete($library)
    } catch {
        if ([DateTime]::UtcNow -ge $end) { throw }
        Start-Sleep -Seconds 1
    }
}
$before = Get-State
$missing = @(
    '遠端桌面服務：已停止'
    '遠端桌面：已開啟'
    'TermWrap 安裝：是'
    'TermWrap 檔案：遺失（TermWrap.dll）'
    'TermWrap 生效：否（*）'
)
$null = Assert-Status '檔案遺失' $missing
Assert-Unchanged '檔案遺失' $before

# 讓 SYSTEM 不能讀取遠端桌面的政策機碼：只有「遠端桌面」無法確認，其他項目仍要印出。
# 驗證腳本也讀取這個機碼，所以這次不比對狀態；放在最後，用完即丟的 VM 不必設回
$base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
$key = $base.OpenSubKey('SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services',
    [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
    [Security.AccessControl.RegistryRights]'ReadPermissions, ChangePermissions')
if ($null -eq $key) { throw '沒有遠端桌面的政策機碼' }
$acl = $key.GetAccessControl([Security.AccessControl.AccessControlSections]::Access)
$acl.AddAccessRule([Security.AccessControl.RegistryAccessRule]::new(
        [Security.Principal.SecurityIdentifier]'S-1-5-18',
        [Security.AccessControl.RegistryRights]::QueryValues,
        [Security.AccessControl.AccessControlType]::Deny))
$key.SetAccessControl($acl)
$key.Dispose()
$base.Dispose()

$missing[1] = '遠端桌面：無法確認'
$result = Assert-Status '無法讀取' $missing 1
if (-not $result.Error.Contains('遠端桌面：')) { throw "stderr 沒有說明無法讀取的項目：$($result.Error)" }
exit 0
