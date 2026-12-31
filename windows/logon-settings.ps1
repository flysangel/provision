# provision:summary 註冊每個使用者第一次登入時套用的介面設定
# provision:reboot no
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end

# 每個設定是一個 Active Setup 元件：Windows 在使用者登入時執行 StubPath，並在使用者自己的登錄記下已執行，
# 所以每個使用者只套用一次（specs/007-windows-accounts-rdp/research.md R6）。
# 這支腳本只寫機器層級的值；目前使用者的設定只由登入時執行的小程式寫入

$LogonComponentRoot = 'HKLM\SOFTWARE\Microsoft\Active Setup\Installed Components'
# Guid 與元件的版本 MUST NOT 改變，否則已套用過的使用者會再套用一次，蓋掉自己的修改
$LogonComponentVersion = '1'
$LogonSettings = @(
    @{ Id = 'this-pc'; Guid = '{2FDCCDF9-C0F4-43A9-808F-C789B0DAC471}'; Name = 'LaunchTo'; Data = 1; Label = '檔案總管預設開啟「此電腦」' }
    @{ Id = 'file-extensions'; Guid = '{6EE02589-2DEB-44FE-9DF2-169A690C449C}'; Name = 'HideFileExt'; Data = 0; Label = '顯示副檔名' }
    @{ Id = 'taskbar-thumbnails'; Guid = '{026A6294-EE25-4469-A680-CAAC0267C582}'; Name = 'ExtendedUIHoverTime'; Data = 2147483647; Label = '停用工作列縮圖預覽' }
)
# 不使用環境變數的值，它可由呼叫者改變。這個目錄與其他項目共用
$LogonDirectory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision'
$LogonProgram = Join-Path $LogonDirectory 'logon-settings.ps1'
# 已量測記錄遺失時的預設值的系統（research.md「實測：原始值」）；四個系統都沒有這三個元件
$LogonPlatforms = @('windows-server-2022', 'windows-server-2025', 'windows-10-22h2', 'windows-11-24h2')

# 由登入的使用者以自己的身分執行，參數是一個設定的識別字。
# 每一行 MUST NOT 以單引號接 @ 開頭，否則這個字串會提早結束
$LogonProgramSource = @'
# 由 provision 的 logon-settings.ps1 寫入，還原時刪除。使用者第一次登入時由 Active Setup 執行，寫入目前使用者的一項設定
param([string]$Setting = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$settings = @{
@SETTINGS@
}

try {
    # 設定必須寫入實際登入的使用者
    if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -eq 'S-1-5-18') {
        [Console]::Error.WriteLine('錯誤：不能以 SYSTEM 套用登入設定，沒有寫入任何值')
        exit 1
    }
    if (-not $settings.ContainsKey($Setting)) {
        [Console]::Error.WriteLine('錯誤：不認得的登入設定，沒有寫入任何值')
        exit 2
    }
    $wanted = $settings[$Setting]
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced')
    try {
        $key.SetValue($wanted.Name, [int]$wanted.Data, [Microsoft.Win32.RegistryValueKind]::DWord)
        if ($key.GetValue($wanted.Name) -ne $wanted.Data) { throw "$($wanted.Name) 讀回後不同" }
    } finally {
        $key.Dispose()
    }
} catch {
    [Console]::Error.WriteLine("錯誤：$($_.Exception.Message)")
    exit 1
}
exit 0
'@

# ---- 要註冊的項目 ----

# 輸出識別字；值不正確時以 2 停止。只在套用時呼叫
function Get-LogonRequestedId {
    $known = @($script:LogonSettings | ForEach-Object { $_.Id })
    $text = [string]$env:PROVISION_LOGON_SETTINGS
    if ($text -eq '') { return $known }
    $requested = @()
    foreach ($part in $text.Split(',')) {
        $id = $part.Trim()
        if ($id -eq '') { Stop-Provision 2 'PROVISION_LOGON_SETTINGS 有空的項目' }
        if ($known -cnotcontains $id) {
            Stop-Provision 2 "PROVISION_LOGON_SETTINGS 有不認得的項目：${id}；可用的是 $($known -join '、')"
        }
        if ($requested -ccontains $id) { Stop-Provision 2 "PROVISION_LOGON_SETTINGS 的項目重複：$id" }
        $requested += $id
    }
    return $requested
}

# ---- 小程式 ----

# 內容的位元組，含 BOM：沒有 BOM 時 Windows PowerShell 5.1 會以系統的字碼頁讀取
function Get-LogonProgramContent {
    $lines = @($script:LogonSettings | ForEach-Object { "    '$($_.Id)' = @{ Name = '$($_.Name)'; Data = $($_.Data) }" })
    $source = $script:LogonProgramSource.Replace('@SETTINGS@', ($lines -join "`n"))
    [byte[]]$content = [byte[]](0xEF, 0xBB, 0xBF) + $ProvisionUtf8.GetBytes($source + "`n")
    return , $content
}

function Test-LogonProgram {
    if (-not [IO.File]::Exists($script:LogonProgram)) { return $false }
    return (Get-ProvisionFileHash $script:LogonProgram) -ceq (Get-ProvisionBytesHash (Get-LogonProgramContent))
}

# 權限由 Program Files 繼承：一般使用者只能讀取與執行
function Set-LogonProgram {
    if (Test-LogonProgram) { return }
    [void][IO.Directory]::CreateDirectory($script:LogonDirectory)
    [IO.File]::WriteAllBytes($script:LogonProgram, (Get-LogonProgramContent))
}

# 只刪除自己的檔案；目錄空了才刪除
function Remove-LogonProgram {
    if (-not [IO.Directory]::Exists($script:LogonDirectory)) { return }
    [IO.File]::Delete($script:LogonProgram)
    if (@([IO.Directory]::GetFileSystemEntries($script:LogonDirectory)).Count -eq 0) {
        [IO.Directory]::Delete($script:LogonDirectory)
    }
}

# ---- 元件 ----

function Get-LogonComponentPath {
    param([hashtable]$Setting)
    return "$script:LogonComponentRoot\$($Setting.Guid)"
}

# 註冊後的整個機碼，格式與 Get-ProvisionRegistryTree 相同，所以比對與寫入都使用共用函式
function New-LogonComponentTree {
    param([hashtable]$Setting)
    $stub = "`"$(Get-ProvisionPowerShell)`" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass " +
        "-File `"$script:LogonProgram`" $($Setting.Id)"
    return [pscustomobject]@{
        path = Get-LogonComponentPath $Setting; exists = $true; missing_from = ''
        subkeys = @('')
        entries = @(
            [pscustomobject]@{ key = ''; name = ''; kind = 'String'; data = "provision：$($Setting.Label)" }
            [pscustomobject]@{ key = ''; name = 'StubPath'; kind = 'String'; data = $stub }
            [pscustomobject]@{ key = ''; name = 'IsInstalled'; kind = 'DWord'; data = '1' }
            [pscustomobject]@{ key = ''; name = 'Version'; kind = 'String'; data = $script:LogonComponentVersion }
        )
    }
}

# 元件不存在的機碼，記錄遺失時使用
function New-LogonMissingTree {
    param([hashtable]$Setting)
    $path = Get-LogonComponentPath $Setting
    return [pscustomobject]@{ path = $path; exists = $false; missing_from = $path; subkeys = @(); entries = @() }
}

# 每個未達成處輸出一個字串
function Get-LogonUnmet {
    $requested = @(Get-LogonRequestedId)
    if (-not (Test-LogonProgram)) { "$script:LogonProgram 不存在或內容不符" }
    foreach ($setting in $script:LogonSettings) {
        if ($requested -ccontains $setting.Id) {
            if (-not (Test-ProvisionRegistryTree (New-LogonComponentTree $setting))) { "登入設定 $($setting.Id) 沒有註冊或內容不符" }
        } elseif ($null -eq (Get-ProvisionMissingKey (Get-LogonComponentPath $setting))) {
            "登入設定 $($setting.Id) 沒有指定，但仍在註冊中"
        }
    }
}

function Set-LogonComponent {
    $requested = @(Get-LogonRequestedId)
    foreach ($setting in $script:LogonSettings) {
        if ($requested -ccontains $setting.Id) {
            Restore-ProvisionRegistryTree (New-LogonComponentTree $setting)
        } else {
            Remove-ProvisionKeyTree (Get-LogonComponentPath $setting)
        }
    }
}

# ---- 執行 ----

Invoke-ProvisionItem -Name 'logon-settings' -Action $Action -Version $Version `
    -ReadOriginal {
        @{ components = @($script:LogonSettings | ForEach-Object { Get-ProvisionRegistryTree (Get-LogonComponentPath $_) }) }
    } `
    -TestApplied {
        # 環境變數也在這裡檢查：這時還沒有建立狀態，已達成時也會檢查
        Get-LogonUnmet
    } `
    -Apply {
        # 先放小程式再註冊：這段期間登入的使用者不會執行到不存在的檔案
        Set-LogonProgram
        Set-LogonComponent
        Write-ProvisionLine '登入設定在下一次登入時生效；每個使用者的每一項只套用一次'
    } `
    -Restore {
        param($original)
        # 不碰任何使用者的值與已執行的記號
        foreach ($tree in @($original.components)) { Restore-ProvisionRegistryTree $tree }
        Remove-LogonProgram
    } `
    -TestRestored {
        param($original)
        foreach ($tree in @($original.components)) {
            if (-not (Test-ProvisionRegistryTree $tree)) { "$($tree.path) 與原值不同" }
        }
        if ([IO.File]::Exists($script:LogonProgram)) { "$script:LogonProgram 還沒有刪除" }
    } `
    -GetDefault {
        param($platform)
        if ($script:LogonPlatforms -contains $platform) {
            @{ components = @($script:LogonSettings | ForEach-Object { New-LogonMissingTree $_ }) }
        }
    }
