# 實測工具在 VM 內的準備動作；由 windows_vm.py 經序列埠送入並以 SYSTEM 執行，不屬於受測腳本。
param([string]$Action = '', [string]$Value = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'

$data = [Environment]::GetFolderPath('CommonApplicationData')
$system = [Environment]::SystemDirectory
# 評估版也使用的 Windows 應用程式識別碼
$windowsApplication = '55c92734-d682-4d71-983e-d6ec3f16059f'

function Remove-StateRecord {
    param([string]$Item)
    if ($Item -cnotmatch '\A[a-z0-9][a-z0-9-]*\z') { throw '項目名稱不正確' }
    $file = Join-Path $data "provision\state\$Item.json"
    if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
}

# 只放入公開金鑰；沒有安裝過 sshd 時以 3 結束，不建立它的目錄
function Add-AuthorizedKey {
    param([string]$Key)
    if (-not [IO.Directory]::Exists("$data\ssh")) { exit 3 }
    $file = "$data\ssh\administrators_authorized_keys"
    $lines = @(if ([IO.File]::Exists($file)) { [IO.File]::ReadAllLines($file) })
    if ($lines -cnotcontains $Key) { [IO.File]::WriteAllLines($file, [string[]]($lines + $Key)) }
    # 其他帳號可以寫入時，sshd 會拒絕使用這個檔案
    $null = & "$system\icacls.exe" $file /inheritance:r /grant '*S-1-5-18:F' '*S-1-5-32-544:F'
    if ($LASTEXITCODE -ne 0) { throw '無法設定金鑰檔的權限' }
}

function Install-Sshd {
    $found = @(Get-WindowsCapability -Online -Name 'OpenSSH.Server*' -ErrorAction Stop)
    if ($found.Count -eq 0) { throw '找不到 OpenSSH Server 的能力' }
    if ([string]$found[0].State -ne 'Installed') {
        $null = Add-WindowsCapability -Online -Name $found[0].Name -ErrorAction Stop
    }
    $rules = @(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object { $_.Name -eq 'provision-agent-ssh' })
    if ($rules.Count -eq 0) {
        $null = New-NetFirewallRule -Name 'provision-agent-ssh' -DisplayName 'provision agent ssh' -Direction Inbound `
            -Action Allow -Protocol TCP -LocalPort 22 -Profile Any -ErrorAction Stop
    }
    Set-Service -Name 'sshd' -StartupType Automatic -ErrorAction Stop
    Start-Service -Name 'sshd' -ErrorAction Stop
    (Get-Service -Name 'sshd').WaitForStatus('Running', [TimeSpan]::FromSeconds(60))
}

# 一行 JSON：建立底層時核對系統與啟用狀態
function Get-SystemState {
    $windows = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $products = @(Get-CimInstance -ClassName SoftwareLicensingProduct -ErrorAction Stop `
            -Filter "ApplicationID = '$windowsApplication' AND PartialProductKey IS NOT NULL")
    ConvertTo-Json -Compress -InputObject @{
        build             = [int]$windows.CurrentBuildNumber
        installation_type = [string]$windows.InstallationType
        edition_id        = [string]$windows.EditionID
        licensed          = @($products | Where-Object { $_.LicenseStatus -eq 1 }).Count -gt 0
    }
}

if ($Action -ceq 'delete-record') {
    Remove-StateRecord $Value
} elseif ($Action -ceq 'authorize-key') {
    Add-AuthorizedKey $Value
} elseif ($Action -ceq 'install-sshd') {
    Install-Sshd
} elseif ($Action -ceq 'system') {
    Get-SystemState
} elseif ($Action -ceq 'activate') {
    # //B 不顯示視窗
    & "$system\cscript.exe" //B //Nologo "$system\slmgr.vbs" /ato
    if ($LASTEXITCODE -ne 0) { throw '無法啟用 Windows' }
} else {
    throw '不認得的動作'
}
exit 0
