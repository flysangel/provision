# 讀回 system-tweaks 的狀態；不改動系統，不使用共用區段。
# -Expect applied 另外檢查執行中的 pagefile，所以要在重開機後執行
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

# 輸出「型別:內容」；機碼與值不存在時分別是 NoKey 與 NoValue
function Get-ValueText {
    param([string]$Path, [string]$Name)
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
    $key = $base.OpenSubKey($Path)
    if ($null -eq $key) { return 'NoKey' }
    try {
        if ($key.GetValueNames() -notcontains $Name) { return 'NoValue' }
        $kind = [string]$key.GetValueKind($Name)
        $data = @($key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames'))
    } finally {
        $key.Dispose()
    }
    # 多行時加上行數；| 不能用在路徑中，適合當分隔
    $text = if ($kind -eq 'MultiString') { "$($data.Count):$($data -join '|')" } else { $data -join ',' }
    return "${kind}:$($text -replace '[\r\n]+', ' ')"
}

Add-Type -Namespace ProvisionVerify -Name Power -MemberDefinition @'
[DllImport("powrprof.dll", SetLastError = true)]
[return: MarshalAs(UnmanagedType.U1)]
public static extern bool GetPwrCapabilities([Out] byte[] capabilities);
'@
$capabilities = New-Object byte[] 256
if (-not [ProvisionVerify.Power]::GetPwrCapabilities($capabilities)) { throw '無法讀取系統的電源能力' }
# SYSTEM_POWER_CAPABILITIES 的 SystemS4
$supported = $capabilities[6] -ne 0

$root = [IO.Path]::GetPathRoot([Environment]::SystemDirectory)
$policy = 'SOFTWARE\Policies\Microsoft\Windows\Explorer'
$classes = 'SOFTWARE\Classes'
$oneDrive = 'CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}'
$state = @{
    'explorer.HideRecentJumplists'   = Get-ValueText $policy 'HideRecentJumplists'
    'explorer.HideRecentlyAddedApps' = Get-ValueText $policy 'HideRecentlyAddedApps'
    'explorer.NoRecentDocsHistory'   = Get-ValueText 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'NoRecentDocsHistory'
    'hibernate.enabled'              = Get-ValueText 'SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled'
    # 使用中的系統檔案無法以 File.Exists 判斷，改為列出目錄
    'hibernate.file'                 = [string](@([IO.Directory]::GetFiles($root, 'hiberfil.sys')).Count -gt 0)
    'hibernate.supported'            = [string]$supported
    'onedrive.pinned'                = Get-ValueText "$classes\$oneDrive" 'System.IsPinnedToNameSpaceTree'
    'onedrive.pinned-wow64'          = Get-ValueText "$classes\Wow6432Node\$oneDrive" 'System.IsPinnedToNameSpaceTree'
    'pagefile.setting'               = Get-ValueText 'SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'PagingFiles'
}

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $expected = @{
        'explorer.HideRecentJumplists'   = 'DWord:1'
        'explorer.HideRecentlyAddedApps' = 'DWord:1'
        'explorer.NoRecentDocsHistory'   = 'DWord:1'
        'onedrive.pinned'                = 'DWord:0'
        'onedrive.pinned-wow64'          = 'DWord:0'
        'pagefile.setting'               = "MultiString:1:${root}pagefile.sys 128 512"
    }
    if ($supported) {
        $expected['hibernate.enabled'] = 'DWord:0'
        $expected['hibernate.file'] = 'False'
    }
    $unmet = @($names | Where-Object { $expected.ContainsKey($_) -and $state[$_] -ne $expected[$_] })

    # 執行中的檔案與大小不放進 state：設定改變後要重開機才會相符，自動管理的大小也可能每次開機不同
    $files = @(Get-CimInstance -ClassName Win32_PageFileUsage -ErrorAction Stop)
    if ($files.Count -ne 1 -or $files[0].Name -ne "${root}pagefile.sys" -or
        $files[0].AllocatedBaseSize -lt 128 -or $files[0].AllocatedBaseSize -gt 512) {
        $actual = @($files | ForEach-Object { "$($_.Name) $($_.AllocatedBaseSize) MB" }) -join '、'
        $unmet += "執行中的 pagefile（$actual）"
    }
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
