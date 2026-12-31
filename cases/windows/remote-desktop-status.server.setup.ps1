# Windows Server 的狀態檢查：依序是沒有安裝、已安裝並帶入授權設定；每次執行前後的狀態相同（US3-18、FR-013）。
# script 流程不重開機，所以安裝後的角色是「等待重開機」，授權設定讀自政策機碼。授權設定由案例的 environment 帶入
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

# 核對結束碼、每一行與執行前後的狀態
function Assert-Status {
    param([string]$Label, [string[]]$Expected)
    $before = Get-State
    $result = Invoke-Script 'remote-desktop-status.ps1'
    $text = "$($result.Output)$($result.Error)"
    if ($result.Code -ne 0) { throw "${Label}：結束碼應該是 0，實際是 $($result.Code)：`n$text" }
    $lines = @($result.Output -split '\r?\n' | Where-Object { $_ -and -not $_.StartsWith('provision 版本：') })
    if (($lines -join "`n") -cne ($Expected -join "`n")) {
        throw "${Label}：輸出不符，預期：`n$($Expected -join "`n")`n實際：`n$text"
    }
    $after = Get-State
    if ($after -cne $before) { throw "${Label}：執行狀態檢查後的狀態不同：`n$before`n實際：`n$after" }
}

# 乾淨的系統沒有開啟遠端桌面；服務可能由系統自行啟動，所以依實際狀態核對
$service = if ((Get-Service -Name 'TermService').Status -eq 'Running') { '執行中' } else { '已停止' }
Assert-Status '沒有安裝' @(
    "遠端桌面服務：$service"
    '遠端桌面：已關閉'
    '工作階段主機角色：否'
    '授權模式：沒有設定'
    '授權伺服器：沒有設定'
    '同一使用者多個工作階段：不允許'
)

$applied = Invoke-Script 'rds-host.ps1' 'apply'
if ($applied.Code -ne 0) { throw "無法安裝角色，結束碼是 $($applied.Code)：`n$($applied.Output)$($applied.Error)" }
Assert-Status '已安裝' @(
    '遠端桌面服務：執行中'
    '遠端桌面：已開啟'
    '工作階段主機角色：等待重開機'
    '授權模式：每裝置'
    '授權伺服器：license.example.invalid'
    '同一使用者多個工作階段：允許'
)
exit 0
