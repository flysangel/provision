# provision:summary 隱藏最近使用項目與 OneDrive 側邊欄、關閉休眠並固定 pagefile 大小
# provision:reboot yes
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end

# 只寫機器層級的設定，因為腳本可能以 SYSTEM 執行。
# 待確認：NoRecentDocsHistory 寫在 HKLM 是否有效；使用者自己的 OneDrive 設定是否會蓋過這裡的值
$ExplorerPolicy = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Explorer'
$OneDriveId = '{018D5C66-4533-4307-9B53-224DE2ED1FE6}'
$ExplorerValues = @(
    @{ Path = $ExplorerPolicy; Name = 'HideRecentlyAddedApps'; Data = '1' }
    @{ Path = $ExplorerPolicy; Name = 'HideRecentJumplists'; Data = '1' }
    @{ Path = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'; Name = 'NoRecentDocsHistory'; Data = '1' }
    @{ Path = "HKLM\SOFTWARE\Classes\CLSID\$OneDriveId"; Name = 'System.IsPinnedToNameSpaceTree'; Data = '0' }
    @{ Path = "HKLM\SOFTWARE\Classes\Wow6432Node\CLSID\$OneDriveId"; Name = 'System.IsPinnedToNameSpaceTree'; Data = '0' }
)
$PowerKey = 'HKLM\SYSTEM\CurrentControlSet\Control\Power'
$MemoryKey = 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
# 例如 C:\
$SystemRoot = [IO.Path]::GetPathRoot([Environment]::SystemDirectory)
$PagingFile = "${SystemRoot}pagefile.sys 128 512"

# 系統是否支援休眠（S4）。不看 HiberFilePresent：關閉休眠後它也是 false，不代表不支援。
# 待確認：關閉休眠後 SystemS4 是否仍是 true；所以還原依套用前記下的結果，不重新判斷
function Test-HibernateSupport {
    if (-not ('Provision.PowerCapabilities' -as [type])) {
        Add-Type -Namespace Provision -Name PowerCapabilities -ErrorAction Stop -MemberDefinition @'
[DllImport("powrprof.dll", SetLastError = true)]
[return: MarshalAs(UnmanagedType.U1)]
public static extern bool GetPwrCapabilities([Out] byte[] capabilities);
'@
    }
    # SYSTEM_POWER_CAPABILITIES 不到 256 位元組；開頭都是 BOOLEAN，SystemS4 是第 7 個
    $capabilities = New-Object byte[] 256
    if (-not [Provision.PowerCapabilities]::GetPwrCapabilities($capabilities)) { throw '無法讀取系統的電源能力' }
    return $capabilities[6] -ne 0
}

# 使用中的系統檔案無法以 File.Exists 判斷，改為列出目錄
function Test-HibernateFile {
    return @([IO.Directory]::GetFiles($script:SystemRoot, 'hiberfil.sys')).Count -gt 0
}

function Test-DWordValue {
    param([string]$Path, [string]$Name, [string]$Data)
    $now = Get-ProvisionRegistryValue $Path $Name
    return $now.exists -and $now.kind -eq 'DWord' -and $now.data -eq $Data
}

function Test-PagingFile {
    $now = Get-ProvisionRegistryValue $script:MemoryKey 'PagingFiles'
    $lines = @($now.data)
    return $now.exists -and $now.kind -eq 'MultiString' -and $lines.Count -eq 1 -and $lines[0] -eq $script:PagingFile
}

Invoke-ProvisionItem -Name 'system-tweaks' -Action $Action -Version $Version `
    -SkipApply {
        # 只說明略過休眠；沒有輸出字串，其他步驟照常執行
        if (-not (Test-HibernateSupport)) { Write-ProvisionLine '略過：這台機器不支援休眠，不改動休眠設定' }
    } `
    -ReadOriginal {
        @{
            explorer     = @($script:ExplorerValues | ForEach-Object { Get-ProvisionRegistryValue $_.Path $_.Name })
            hibernate    = @{
                supported = Test-HibernateSupport
                file      = Test-HibernateFile
                enabled   = Get-ProvisionRegistryValue $script:PowerKey 'HibernateEnabled'
            }
            paging_files = Get-ProvisionRegistryValue $script:MemoryKey 'PagingFiles'
        }
    } `
    -TestApplied {
        foreach ($value in $script:ExplorerValues) {
            if (-not (Test-DWordValue $value.Path $value.Name $value.Data)) { "$($value.Path) 的 $($value.Name) 不是 $($value.Data)" }
        }
        if (Test-HibernateSupport) {
            if (-not (Test-DWordValue $script:PowerKey 'HibernateEnabled' '0')) { 'HibernateEnabled 不是 0' }
            if (Test-HibernateFile) { 'hiberfil.sys 仍然存在' }
        }
        if (-not (Test-PagingFile)) { "PagingFiles 不是「$($script:PagingFile)」" }
    } `
    -Apply {
        foreach ($value in $script:ExplorerValues) {
            Set-ProvisionRegistryValue $value.Path $value.Name 'DWord' $value.Data
        }
        if (Test-HibernateSupport) {
            Invoke-ProvisionCommand 'powercfg.exe' @('/hibernate', 'off')
            # 待確認：原本就關閉而沒有這個值時，powercfg 是否會寫入
            if (-not (Test-DWordValue $script:PowerKey 'HibernateEnabled' '0')) {
                Set-ProvisionRegistryValue $script:PowerKey 'HibernateEnabled' 'DWord' 0
            }
        }
        if (-not (Test-PagingFile)) {
            Set-ProvisionRegistryValue $script:MemoryKey 'PagingFiles' 'MultiString' @($script:PagingFile)
        }
    } `
    -Restore {
        param($original)
        foreach ($snapshot in @($original.explorer)) { Restore-ProvisionRegistryValue $snapshot }
        if ($original.hibernate.supported) {
            if ($original.hibernate.file -ne (Test-HibernateFile)) {
                $mode = if ($original.hibernate.file) { 'on' } else { 'off' }
                Invoke-ProvisionCommand 'powercfg.exe' @('/hibernate', $mode)
            }
            # powercfg 會改寫這個值，所以最後才設回；原本不存在時會刪除
            Restore-ProvisionRegistryValue $original.hibernate.enabled
        }
        Restore-ProvisionRegistryValue $original.paging_files
    } `
    -TestRestored {
        param($original)
        foreach ($snapshot in @($original.explorer)) {
            if (-not (Test-ProvisionRegistryValue $snapshot)) { "$($snapshot.path) 的 $($snapshot.name) 與原值不同" }
        }
        if ($original.hibernate.supported) {
            if (-not (Test-ProvisionRegistryValue $original.hibernate.enabled)) { 'HibernateEnabled 與原值不同' }
            if ($original.hibernate.file -ne (Test-HibernateFile)) { 'hiberfil.sys 是否存在與原本不同' }
        }
        if (-not (Test-ProvisionRegistryValue $original.paging_files)) { 'PagingFiles 與原值不同' }
    } `
    -RebootMessage 'pagefile 的大小與位置'
