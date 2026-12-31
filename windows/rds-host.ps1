# provision:summary 安裝遠端桌面工作階段主機，讓多人同時連線
# provision:reboot yes
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end
# provision:remote-desktop begin
# provision:remote-desktop end

# 安裝 Windows Server 內建的 RDS-RD-Server，不自行重開機。授權設定只寫入帶入的項目，沒有帶入的維持原狀。
# RDS CAL 由使用者自行取得；寬限期只讀取剩餘天數，不改動。

$RdsHostRole = 'RDS-RD-Server'
# 實測（Windows Server 2022、2025）：安裝角色時新增的功能，第一個是上層
$RdsHostFeatures = @('Remote-Desktop-Services', 'RDS-RD-Server')
# 已量測記錄遺失時的預設值的系統（research.md「實測：原始值」）；兩個系統相同
$RdsHostPlatforms = @('windows-server-2022', 'windows-server-2025')

# 確認是 Windows Server 之後才是 $true；結尾的提醒依它判斷能不能讀取角色
$RdsHostSupported = $false
# 這次帶入的設定，全部檢查通過後才設定。Values 是要寫入的政策值，其他欄位是生效後應讀回的內容，空的表示沒有帶入
$RdsHostInput = [pscustomobject]@{ Values = @(); Mode = ''; Servers = @(); Sessions = '' }

# ---- 帶入的設定 ----

function Test-RdsHostServerName {
    param([string]$Text)
    if ($Text.Contains(':')) {
        # 先限制字元：TryParse 也接受中括號、埠與前綴長度
        if ($Text -cnotmatch '\A[0-9A-Fa-f:.]+\z') { return $false }
        $address = $null
        return [Net.IPAddress]::TryParse($Text, [ref]$address)
    }
    if ($Text -match '\A[0-9.]+\z') {
        $octet = '(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
        return $Text -match "\A$octet(?:\.$octet){3}\z"
    }
    $label = '[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?'
    return $Text.Length -le 253 -and $Text -match "\A$label(?:\.$label)*\z"
}

# 輸出去掉空白的每個授權伺服器
function ConvertFrom-RdsHostServerList {
    param([string]$Text)
    $seen = @()
    foreach ($part in $Text.Split(',')) {
        $server = $part.Trim()
        if ($server -eq '') { Stop-Provision 2 'PROVISION_RDS_LICENSE_SERVERS 有空的項目；格式是以逗號分隔的主機名稱或 IP' }
        if (-not (Test-RdsHostServerName $server)) {
            Stop-Provision 2 "PROVISION_RDS_LICENSE_SERVERS 的「${server}」不是正確的主機名稱或 IP"
        }
        if ($seen -contains $server) { Stop-Provision 2 "PROVISION_RDS_LICENSE_SERVERS 的「${server}」重複" }
        $seen += $server
        $server
    }
}

# 讀取並檢查環境變數；空字串等同沒有帶入
function Read-RdsHostInput {
    $mode = [string]$env:PROVISION_RDS_LICENSING_MODE
    $servers = [string]$env:PROVISION_RDS_LICENSE_SERVERS
    $sessions = [string]$env:PROVISION_RDS_MULTIPLE_SESSIONS
    $result = [pscustomobject]@{ Values = @(); Mode = ''; Servers = @(); Sessions = '' }

    if ($mode -ne '' -and @('per-device', 'per-user') -cnotcontains $mode) {
        Stop-Provision 2 'PROVISION_RDS_LICENSING_MODE 必須是 per-device 或 per-user'
    }
    if ($sessions -ne '' -and @('allow', 'deny') -cnotcontains $sessions) {
        Stop-Provision 2 'PROVISION_RDS_MULTIPLE_SESSIONS 必須是 allow 或 deny'
    }
    if (($mode -eq '') -ne ($servers -eq '')) {
        Stop-Provision 2 'PROVISION_RDS_LICENSING_MODE 與 PROVISION_RDS_LICENSE_SERVERS 必須一起帶入'
    }

    if ($mode -ne '') {
        $perUser = $mode -ceq 'per-user'
        $result.Mode = if ($perUser) { '每使用者' } else { '每裝置' }
        $result.Servers = @(ConvertFrom-RdsHostServerList $servers)
        $number = if ($perUser) { '4' } else { '2' }
        $result.Values += New-ProvisionRegistrySnapshot $ProvisionTerminalPolicyKey 'LicensingMode' 'DWord' $number
        $result.Values += New-ProvisionRegistrySnapshot $ProvisionTerminalPolicyKey 'LicenseServers' 'String' ($result.Servers -join ',')
    }
    if ($sessions -ne '') {
        $allowed = $sessions -ceq 'allow'
        $result.Sessions = if ($allowed) { '允許' } else { '不允許' }
        $single = if ($allowed) { '0' } else { '1' }
        $result.Values += New-ProvisionRegistrySnapshot $ProvisionTerminalPolicyKey 'fSingleSessionPerUser' 'DWord' $single
    }
    return $result
}

# 套用前的全部檢查，這時還沒有建立狀態或改動系統。不輸出任何內容：SkipApply 的輸出會被當成略過的原因
function Initialize-RdsHostInput {
    # 用戶端沒有 Get-WindowsFeature，所以最先檢查
    if ($script:RdsHostPlatforms -notcontains (Get-ProvisionPlatform)) {
        Stop-Provision 3 '遠端桌面工作階段主機只能在 Windows Server 安裝；Windows 10／11 請改用 termwrap'
    }
    $script:RdsHostSupported = $true
    $settings = Read-RdsHostInput
    Assert-ProvisionRemoteDesktopAllowed
    if ($settings.Mode -eq '每使用者') {
        $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        if (-not $computer.PartOfDomain) {
            Write-ProvisionWarning '這台機器沒有加入網域；「每使用者」授權模式需要 Active Directory，仍依指定的內容設定'
        }
    }
    $script:RdsHostInput = $settings
}

# 每個未達成處輸出一個字串；沒有帶入的設定不檢查
function Get-RdsHostSettingUnmet {
    foreach ($value in $script:RdsHostInput.Values) {
        if (-not (Test-ProvisionRegistryValue $value)) { "政策 $($value.name) 不是 $($value.data)" }
    }
}

# 服務讀到的內容；角色還沒有生效時，Get-ProvisionSessionHostState 改用政策機碼的值
function Get-RdsHostActiveUnmet {
    $wanted = $script:RdsHostInput
    if (@($wanted.Values).Count -eq 0) { return }
    $state = Get-ProvisionSessionHostState
    if ($wanted.Mode) {
        if ($state.LicensingMode -ne $wanted.Mode) { "讀回的授權模式是「$($state.LicensingMode)」，不是「$($wanted.Mode)」" }
        $expected = @($wanted.Servers | Sort-Object) -join ','
        $actual = @($state.LicenseServers | Sort-Object) -join ','
        if ($actual -ne $expected) { "讀回的授權伺服器是「${actual}」，不是「${expected}」" }
    }
    if ($wanted.Sessions -and $state.MultipleSessions -ne $wanted.Sessions) {
        "讀回的同一使用者多個工作階段是「$($state.MultipleSessions)」，不是「$($wanted.Sessions)」"
    }
}

function Set-RdsHostSetting {
    foreach ($value in $script:RdsHostInput.Values) {
        if (-not (Test-ProvisionRegistryValue $value)) {
            Set-ProvisionRegistryValue $value.path $value.name $value.kind $value.data
        }
    }
}

# ---- 角色 ----

# InstallPending 表示已排定安裝、等待重開機。Available、Removed（沒有安裝來源）與 UninstallPending 都不算已安裝
function Test-RdsHostPresent {
    param([string]$State)
    return @('Installed', 'InstallPending') -contains $State
}

function Get-RdsHostRoleState {
    $features = @(Get-WindowsFeature -Name $script:RdsHostRole -ErrorAction Stop)
    if ($features.Count -ne 1) { Stop-Provision 1 "無法讀取 $script:RdsHostRole 的安裝狀態" }
    return [string]$features[0].InstallState
}

# 全部已安裝的功能；每個有 Name 與 Parent（上層的名稱）
function Get-RdsHostPresentFeature {
    Get-WindowsFeature -ErrorAction Stop | Where-Object { Test-RdsHostPresent ([string]$_.InstallState) } |
        ForEach-Object { [pscustomobject]@{ Name = [string]$_.Name; Parent = [string]$_.Parent } }
}

function Install-RdsHostRole {
    param([object]$Original)
    $before = @(Get-RdsHostPresentFeature | ForEach-Object { $_.Name })
    if ($before -contains $script:RdsHostRole) { return }
    $known = @(Get-ProvisionInstalled)
    # 套用前就有、之後被使用者移除的功能，補裝後不算由本專案安裝
    $existing = @(if ($null -ne $Original) { $Original.features })
    $ignored = $before + $existing + $known
    # 先記下預計新增的功能，安裝途中被中斷時還原仍會移除；安裝後再改成實際新增的
    $planned = @($script:RdsHostFeatures | Where-Object { $ignored -notcontains $_ })
    Set-ProvisionInstalled ($known + $planned)

    $failure = ''
    try {
        # 需要重開機的警告由結尾的訊息代替
        $result = Install-WindowsFeature -Name $script:RdsHostRole -WarningAction SilentlyContinue -ErrorAction Stop
        if (-not $result.Success) { $failure = "結果是 $($result.ExitCode)" }
    } catch {
        $failure = Get-ProvisionErrorText $_.Exception
    }
    # 回報失敗時仍可能裝上一部分，所以一律重新讀取
    $added = @(Get-RdsHostPresentFeature | ForEach-Object { $_.Name } | Where-Object { $ignored -notcontains $_ })
    Set-ProvisionInstalled ($known + $added)
    if ($failure) {
        Stop-Provision 1 "無法安裝 ${script:RdsHostRole}：${failure}；Windows 有等待重開機的變更時，請先重開機再套用"
    }
}

# 還在系統內、可以移除的 Installed 功能。上層還有不是由本專案安裝的下層時保留，否則會一起移除
function Get-RdsHostRemovable {
    $installed = @(Get-ProvisionInstalled)
    if ($installed.Count -eq 0) { return }
    $present = @(Get-RdsHostPresentFeature)
    foreach ($feature in $present) {
        if ($installed -notcontains $feature.Name) { continue }
        $others = @($present | Where-Object { $_.Parent -eq $feature.Name -and $installed -notcontains $_.Name })
        if ($others.Count -eq 0) { $feature.Name }
    }
}

function Uninstall-RdsHostRole {
    param([bool]$IsDefault)
    $installed = @(Get-ProvisionInstalled)
    if ($installed.Count -eq 0) {
        if ($IsDefault -and (Test-RdsHostPresent (Get-RdsHostRoleState))) {
            Write-ProvisionLine '沒有由本專案安裝工作階段主機角色的紀錄，保留它'
        }
        return
    }
    $names = @(Get-RdsHostRemovable)
    if ($names.Count -gt 0) {
        $result = Uninstall-WindowsFeature -Name $names -Confirm:$false -WarningAction SilentlyContinue -ErrorAction Stop
        if (-not $result.Success) { Stop-Provision 1 "無法移除 $($names -join '、')：結果是 $($result.ExitCode)" }
    }
    $kept = @(Get-RdsHostPresentFeature | Where-Object { $installed -contains $_.Name } | ForEach-Object { $_.Name })
    if ($kept.Count -gt 0) { Write-ProvisionLine "保留 $($kept -join '、')：還有其他角色服務使用它" }
}

# ---- 還原 ----

function Restore-RdsHostRemoteDesktop {
    param([object]$Original)
    $wasOpen = Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal)
    Restore-ProvisionRemoteDesktop 'rds-host' $Original
    if ($wasOpen -and -not (Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal))) {
        Write-ProvisionLine '遠端桌面已設回套用前的關閉狀態；accounts 還沒有還原時，也不能以遠端桌面連線'
    }
}

# 每個不符處輸出一個字串。移除角色後可能要重開機才完成，等待重開機不算不符
function Get-RdsHostRestoreUnmet {
    param([object]$Original)
    foreach ($name in @(Get-RdsHostRemovable)) { "功能 $name 還沒有移除" }
    foreach ($value in @($Original.licensingMode, $Original.licenseServers, $Original.singleSession)) {
        if (-not (Test-ProvisionRegistryValue $value)) { "政策 $($value.name) 與原值不同" }
    }
    Get-ProvisionRemoteDesktopRestoreUnmet 'rds-host' $Original.remoteDesktop
}

# ---- 執行結尾的提醒 ----

# 接在提醒後面的剩餘天數；讀不到時是空字串。角色生效前的天數沒有意義，所以不讀
function Get-RdsHostGraceText {
    try {
        $settings = @(Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName 'Win32_TerminalServiceSetting' -ErrorAction Stop)
        if ($settings.Count -ne 1 -or [string]$settings[0].TerminalServerMode -ne '1') { return '' }
        $result = Invoke-CimMethod -InputObject $settings[0] -MethodName 'GetGracePeriodDays' -ErrorAction Stop
        $days = $result.PSObject.Properties['DaysLeft']
        if ($result.ReturnValue -ne 0 -or $null -eq $days -or $null -eq $days.Value) { return '' }
        if ([long]$days.Value -le 0) { return '；寬限期已過，連線會被拒絕' }
        return "；目前剩餘 $($days.Value) 天"
    } catch {
        return ''
    }
}

# 角色已安裝而沒有任何授權伺服器時輸出一行；沒有安裝時提醒不成立
function Get-RdsHostNotice {
    if (-not (Test-RdsHostPresent (Get-RdsHostRoleState))) { return }
    if (@((Get-ProvisionSessionHostState).LicenseServers).Count -gt 0) { return }
    '提醒：沒有設定 RDS 授權伺服器；需要 RDS CAL，寬限期是 120 天，到期後會拒絕連線' + (Get-RdsHostGraceText)
}

function Write-RdsHostNoticeLine {
    param([string]$Line)
    if ($env:PROVISION_NOTICE_FILE) {
        [IO.File]::AppendAllText($env:PROVISION_NOTICE_FILE, "$Line`n", $ProvisionUtf8)
        return
    }
    $encoding = $null
    try {
        $encoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = $ProvisionUtf8
    } catch {
        # 沒有主控台；重新導向時的輸出仍是 UTF-8
        $encoding = $null
    }
    Write-ProvisionLine $Line
    if ($null -ne $encoding) {
        try { [Console]::OutputEncoding = $encoding } catch { $encoding = $null }
    }
}

# 在流程結束後執行，成功、略過與失敗都一樣；不改變結束碼。
# RdsHostSupported 只在這個行程真的執行套用時才成立，所以還原、用戶端與已交給該版執行時都不提醒
function Write-RdsHostNotice {
    if (-not $script:RdsHostSupported) { return }
    # 流程的設定在這裡已經失效；不設定時 Get-WindowsFeature 會顯示進度
    $ProgressPreference = 'SilentlyContinue'
    try {
        foreach ($line in @(Get-RdsHostNotice)) { Write-RdsHostNoticeLine $line }
    } catch {
        Write-ProvisionWarning "無法確認是否設定了 RDS 授權伺服器：$(Get-ProvisionErrorText $_.Exception)"
    }
}

# ---- 執行 ----

# Invoke-ProvisionItem 會結束腳本，但 finally 仍會執行，所以提醒一定在結果與錯誤之後（research.md R4）。
# RebootMessage 是固定的文字，有任何改動就會印出，所以在文字內說明只改設定時不必重開機
try {
    Invoke-ProvisionItem -Name 'rds-host' -Action $Action -Version $Version `
        -SkipApply { Initialize-RdsHostInput } `
        -ReadOriginal {
            [ordered]@{
                remoteDesktop  = Get-ProvisionRemoteDesktopOriginal
                licensingMode  = Get-ProvisionRegistryValue $script:ProvisionTerminalPolicyKey 'LicensingMode'
                licenseServers = Get-ProvisionRegistryValue $script:ProvisionTerminalPolicyKey 'LicenseServers'
                singleSession  = Get-ProvisionRegistryValue $script:ProvisionTerminalPolicyKey 'fSingleSessionPerUser'
                features       = @(Get-RdsHostPresentFeature | ForEach-Object { $_.Name } |
                        Where-Object { $script:RdsHostFeatures -contains $_ })
            }
        } `
        -TestApplied {
            $found = @(
                $role = Get-RdsHostRoleState
                if (-not (Test-RdsHostPresent $role)) { "$script:RdsHostRole 的狀態是 $role" }
                Get-RdsHostSettingUnmet
                Get-ProvisionRemoteDesktopUnmet 'rds-host'
            )
            $found
            # 其他都達成後才讀取服務的內容：第一次套用前服務可能沒有執行
            if ($found.Count -eq 0) { Get-RdsHostActiveUnmet }
        } `
        -Prepare {
            if ((Get-RdsHostRoleState) -eq 'UninstallPending') {
                Stop-Provision 1 "$script:RdsHostRole 正在等待重開機完成移除；請先重開機再套用，沒有改動系統"
            }
        } `
        -Apply {
            param($original, $prepared)
            # 先安裝角色：失敗時政策與遠端桌面都還沒有改動
            Install-RdsHostRole $original
            Set-RdsHostSetting
            Enable-ProvisionRemoteDesktop 'rds-host'
        } `
        -Restore {
            param($original, $isDefault)
            Uninstall-RdsHostRole $isDefault
            Restore-ProvisionRegistryValue $original.licensingMode
            Restore-ProvisionRegistryValue $original.licenseServers
            Restore-ProvisionRegistryValue $original.singleSession
            # 最後才關閉遠端桌面：經由遠端桌面還原時，連線中斷前其他部分都已完成
            Restore-RdsHostRemoteDesktop $original.remoteDesktop
        } `
        -TestRestored {
            param($original, $isDefault)
            Get-RdsHostRestoreUnmet $original
        } `
        -GetDefault {
            param($platform)
            if ($script:RdsHostPlatforms -contains $platform) {
                @{
                    remoteDesktop  = New-ProvisionRegistrySnapshot $script:ProvisionTerminalServerKey 'fDenyTSConnections' 'DWord' '1'
                    licensingMode  = New-ProvisionRegistrySnapshot $script:ProvisionTerminalPolicyKey 'LicensingMode'
                    licenseServers = New-ProvisionRegistrySnapshot $script:ProvisionTerminalPolicyKey 'LicenseServers'
                    singleSession  = New-ProvisionRegistrySnapshot $script:ProvisionTerminalPolicyKey 'fSingleSessionPerUser'
                    features       = @()
                }
            }
        } `
        -RebootMessage '遠端桌面工作階段主機角色的安裝或移除；只改授權或工作階段設定時立即生效'
} finally {
    Write-RdsHostNotice
}
