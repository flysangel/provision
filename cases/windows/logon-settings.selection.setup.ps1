# 只註冊指定的項目，再次套用時移除沒列出的；不認得的識別字在改動前停止；小程式拒絕以 SYSTEM 執行（US2-4、US2-6、Edge）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding $false
$components = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Active Setup\Installed Components'
$ids = [ordered]@{
    'this-pc'            = '{2FDCCDF9-C0F4-43A9-808F-C789B0DAC471}'
    'file-extensions'    = '{6EE02589-2DEB-44FE-9DF2-169A690C449C}'
    'taskbar-thumbnails' = '{026A6294-EE25-4469-A680-CAAC0267C582}'
}

# 用 ProcessStartInfo 設定環境變數：$env: 不能設成空字串，會變成刪除
function Invoke-Script {
    param([string]$Path, [string]$Arguments = '', [hashtable]$Environment = @{})
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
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

function Invoke-Item {
    param([string]$Action, [string]$Prefix, [hashtable]$Environment = @{})
    $result = Invoke-Script (Join-Path $stage 'logon-settings.ps1') $Action $Environment
    if ($result.Code -ne 0) { throw "$Action 的結束碼是 $($result.Code)：`n$($result.Text)" }
    if ($result.Text -notmatch "(?m)^$Prefix") { throw "$Action 應該回報「$Prefix」：`n$($result.Text)" }
}

function Get-State {
    $result = Invoke-Script (Join-Path $stage 'logon-settings.verify.ps1')
    if ($result.Code -ne 0) { throw "無法讀回狀態：$($result.Text)" }
    $lines = @($result.Text -split '\r?\n' | Where-Object { $_ -like 'state: *' })
    if ($lines.Count -eq 0) { throw '驗證腳本沒有輸出狀態' }
    $status = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\logon-settings', 'Status', '')
    return ($lines + "status: $status") -join "`n"
}

# 存在的元件必須恰好是 Expected，內容依 data-model.md「登入設定」
function Assert-Registered {
    param([string]$Label, [string[]]$Expected = @())
    foreach ($id in $ids.Keys) {
        $key = "$components\$($ids[$id])"
        $exists = Test-Path -LiteralPath "Registry::$key"
        if ($exists -ne ($Expected -contains $id)) { throw "${Label}：元件 $id 是否存在應該是 $($Expected -contains $id)" }
        if (-not $exists) { continue }
        $stub = [string][Microsoft.Win32.Registry]::GetValue($key, 'StubPath', '')
        if ($stub -notlike '*logon-settings.ps1*' -or $stub -notmatch "$id\W*\z") { throw "${Label}：元件 $id 的 StubPath 不符：$stub" }
        $version = [string][Microsoft.Win32.Registry]::GetValue($key, 'Version', '')
        $installed = [string][Microsoft.Win32.Registry]::GetValue($key, 'IsInstalled', '')
        if ($version -ne '1' -or $installed -ne '1') { throw "${Label}：元件 $id 的 Version 是 $version，IsInstalled 是 $installed" }
    }
}

function Assert-Rejected {
    param([string]$Value)
    $before = Get-State
    $result = Invoke-Script (Join-Path $stage 'logon-settings.ps1') 'apply' @{ PROVISION_LOGON_SETTINGS = $Value }
    if ($result.Code -ne 2) { throw "「$Value」的結束碼應該是 2，實際是 $($result.Code)：`n$($result.Text)" }
    $after = Get-State
    if ($after -cne $before) { throw "「$Value」被拒絕之後狀態不同：`n$after" }
}

if (-not [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) { throw '前置不符：不是以 SYSTEM 執行' }

# 還沒有套用過：拒絕時不建立狀態，也不註冊排在前面的項目
Assert-Rejected 'this-pc,no-such-setting'
Assert-Registered '拒絕之後'

Invoke-Item 'apply' '成功：' @{ PROVISION_LOGON_SETTINGS = 'file-extensions' }
Assert-Registered '只註冊一項' 'file-extensions'
Invoke-Item 'apply' '略過：' @{ PROVISION_LOGON_SETTINGS = 'file-extensions' }
Assert-Rejected 'no-such-setting'
Assert-Registered '已註冊一項時拒絕之後' 'file-extensions'

Invoke-Item 'apply' '成功：' @{ PROVISION_LOGON_SETTINGS = 'this-pc,taskbar-thumbnails' }
Assert-Registered '改成另外兩項' 'this-pc', 'taskbar-thumbnails'
Invoke-Item 'apply' '成功：' @{ PROVISION_LOGON_SETTINGS = 'taskbar-thumbnails' }
Assert-Registered '減少成一項' 'taskbar-thumbnails'
Invoke-Item 'apply' '成功：' @{ PROVISION_LOGON_SETTINGS = '' }
Assert-Registered '空字串是全部' @($ids.Keys)

# 先給 SYSTEM 不同於套用值的內容，才看得出小程式有沒有寫入
$advanced = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$values = [ordered]@{ LaunchTo = 2; HideFileExt = 1; ExtendedUIHoverTime = 400 }
foreach ($name in $values.Keys) { [Microsoft.Win32.Registry]::SetValue($advanced, $name, $values[$name], 'DWord') }
$program = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\logon-settings.ps1'
if (-not (Test-Path -LiteralPath $program)) { throw '小程式不存在' }
foreach ($id in $ids.Keys) {
    $result = Invoke-Script $program $id
    if ($result.Code -ne 1) { throw "以 SYSTEM 執行小程式 $id 的結束碼應該是 1，實際是 $($result.Code)：`n$($result.Text)" }
    foreach ($name in $values.Keys) {
        $now = [string][Microsoft.Win32.Registry]::GetValue($advanced, $name, '')
        if ($now -ne [string]$values[$name]) { throw "以 SYSTEM 執行小程式 $id 改動了 ${name}：$now" }
    }
}

Invoke-Item 'restore' '成功：'
Assert-Registered '還原之後'
if (Test-Path -LiteralPath $program) { throw '還原後小程式仍存在' }
exit 0
