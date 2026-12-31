# 授權設定不正確或只帶入其中一個時在改動前以 2 停止：狀態與角色不變（US3-15、FR-019）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding $false
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

# 用 ProcessStartInfo 設定環境變數：$env: 不能設成空字串，會變成刪除
function Invoke-Script {
    param([string]$Name, [string]$Arguments = '', [hashtable]$Environment = @{})
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $powershell
    $info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$(Join-Path $stage $Name)`" $Arguments"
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

# 驗證腳本的狀態，加上另外讀取的角色狀態
function Get-State {
    $result = Invoke-Script 'rds-host.verify.ps1'
    if ($result.Code -ne 0) { throw "無法讀回狀態：$($result.Text)" }
    $states = @($result.Text -split '\r?\n' | Where-Object { $_ -like 'state: *' })
    if ($states.Count -eq 0) { throw '驗證腳本沒有輸出狀態' }
    $features = @(Get-WindowsFeature -Name 'Remote-Desktop-Services', 'RDS-RD-Server' -ErrorAction Stop |
            ForEach-Object { "$($_.Name)=$($_.InstallState)" })
    return ($states + $features) -join "`n"
}

function Assert-NoStatus {
    param([string]$Label)
    $status = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\rds-host', 'Status', '')
    if ($status) { throw "${Label}：留下狀態 $status" }
}

$servers = 'license.example.invalid,192.0.2.10'
$rejected = [ordered]@{
    '只有授權模式'       = @{ PROVISION_RDS_LICENSING_MODE = 'per-device' }
    '只有授權伺服器'      = @{ PROVISION_RDS_LICENSE_SERVERS = $servers }
    '授權伺服器是空字串'    = @{ PROVISION_RDS_LICENSING_MODE = 'per-device'; PROVISION_RDS_LICENSE_SERVERS = '' }
    '授權模式是空字串'     = @{ PROVISION_RDS_LICENSING_MODE = ''; PROVISION_RDS_LICENSE_SERVERS = $servers }
    '授權模式不正確'      = @{ PROVISION_RDS_LICENSING_MODE = 'per-server'; PROVISION_RDS_LICENSE_SERVERS = $servers }
    '授權模式是登錄的值'    = @{ PROVISION_RDS_LICENSING_MODE = '2'; PROVISION_RDS_LICENSE_SERVERS = $servers }
    '伺服器名稱有空白'     = @{ PROVISION_RDS_LICENSING_MODE = 'per-device'; PROVISION_RDS_LICENSE_SERVERS = 'license server' }
    '第二個伺服器名稱不正確'  = @{ PROVISION_RDS_LICENSING_MODE = 'per-user'; PROVISION_RDS_LICENSE_SERVERS = 'license.example.invalid,https://192.0.2.10/' }
    '多個工作階段的值不正確'  = @{ PROVISION_RDS_MULTIPLE_SESSIONS = 'yes' }
    '授權正確但多個工作階段不正確' = @{
        PROVISION_RDS_LICENSING_MODE = 'per-device'; PROVISION_RDS_LICENSE_SERVERS = $servers; PROVISION_RDS_MULTIPLE_SESSIONS = '1'
    }
}

$before = Get-State
foreach ($label in $rejected.Keys) {
    $result = Invoke-Script 'rds-host.ps1' 'apply' $rejected[$label]
    if ($result.Code -ne 2) { throw "${label}：結束碼應該是 2，實際是 $($result.Code)：`n$($result.Text)" }
    if ($result.Text -notmatch '(?m)^錯誤：') { throw "${label}：沒有說明原因：`n$($result.Text)" }
    Assert-NoStatus $label
}
$after = Get-State
if ($after -cne $before) { throw "拒絕之後系統的狀態不同，之前：`n$before`n之後：`n$after" }

# 還原不讀取這些變數，所以不正確的值不影響它
$result = Invoke-Script 'rds-host.ps1' 'restore' @{ PROVISION_RDS_LICENSING_MODE = 'per-server' }
if ($result.Code -ne 0 -or $result.Text -notmatch '(?m)^略過：') {
    throw "沒有套用時的還原應該是略過，結束碼是 $($result.Code)：`n$($result.Text)"
}
exit 0
