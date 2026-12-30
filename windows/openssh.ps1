# provision:summary 安裝 OpenSSH 並開放 22 埠
# provision:reboot yes
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end

# 檔頭的 reboot 是 yes，為了實測重開機後仍可連線；套用後不需要重開機，所以沒有 RebootMessage。

$CapabilityNames = @('OpenSSH.Client~~~~0.0.1.0', 'OpenSSH.Server~~~~0.0.1.0')
$ServiceKey = 'HKLM\SYSTEM\CurrentControlSet\Services\sshd'
$UpdatePolicyKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
$RuleName = 'provision-openssh-22'
$TaskName = 'provision-openssh-restore'
# 沒有量測依據的初始值。前景先放棄等待，工作仍可在自己的時限內完成
$WaitMinutes = 45
$TaskMinutes = 60

# 記錄遺失時的預設值，以系統識別字為鍵，格式與 ReadOriginal 相同。由乾淨的 VM 量測後才能填入；
# 沒有列出的系統在還原時會於改動前停止
$OpensshDefaults = @{}

# ---- 能力 ----

function Get-OpensshWsusHint {
    if ((Get-ProvisionRegistryValue $script:UpdatePolicyKey 'UseWUServer').data -ne '1') { return '' }
    return '；這台機器指向 WSUS，它可能沒有提供 OpenSSH'
}

# InstallPending 表示已安裝、等待重開機完成
function Test-OpensshPresent {
    param([string]$State)
    return @('Installed', 'InstallPending') -contains $State
}

# 依序輸出 Client 與 Server 的 name 與 state；Windows 沒有列出時視為 NotPresent
function Get-OpensshCapability {
    try {
        $found = @(Get-WindowsCapability -Online -Name 'OpenSSH.*' -ErrorAction Stop)
    } catch {
        Stop-Provision 1 "無法讀取 OpenSSH 的安裝狀態：$(Get-ProvisionErrorText $_.Exception)$(Get-OpensshWsusHint)"
    }
    foreach ($default in $script:CapabilityNames) {
        $prefix = $default.Split('~')[0] + '~*'
        $candidates = @($found | Where-Object { $_.Name -like $prefix })
        $candidates = @($candidates | Where-Object { Test-OpensshPresent ([string]$_.State) }) + $candidates
        if ($candidates.Count -gt 0) {
            [pscustomobject]@{ name = [string]$candidates[0].Name; state = [string]$candidates[0].State }
        } else {
            [pscustomobject]@{ name = $default; state = 'NotPresent' }
        }
    }
}

function Get-OpensshCapabilityState {
    param([string]$Name)
    $found = @(Get-OpensshCapability | Where-Object { $_.name -eq $Name })
    if ($found.Count -eq 0) { return 'NotPresent' }
    return $found[0].state
}

function Install-OpensshCapability {
    param([string]$Name, [object]$Original)
    $failure = ''
    try {
        $null = Add-WindowsCapability -Online -Name $Name -ErrorAction Stop
    } catch {
        $failure = "無法安裝 ${Name}：$(Get-ProvisionErrorText $_.Exception)$(Get-OpensshWsusHint)"
    }
    # 回報失敗時仍可能已經裝上；這時也要記下，還原才會移除
    $added = $true
    if ($failure) {
        try { $added = Test-OpensshPresent (Get-OpensshCapabilityState $Name) } catch { $added = $false }
    }
    # 原本就有、套用後被使用者移除的能力，補裝後不算由本專案安裝（FR-017）
    $wasPresent = $null -ne $Original -and @($Original.installed) -contains $Name
    $known = @(Get-ProvisionInstalled)
    if ($added -and -not $wasPresent -and $known -notcontains $Name) { Set-ProvisionInstalled ($known + $Name) }
    if ($failure) { Stop-Provision 1 $failure }
}

# ---- sshd 服務 ----

# start 是 sc.exe 使用的名稱：auto、delayed-auto、demand、disabled
function Get-OpensshService {
    $service = Get-Service -Name 'sshd' -ErrorAction SilentlyContinue
    if ($null -eq $service) { return [pscustomobject]@{ exists = $false; start = ''; running = $false } }
    $type = (Get-ProvisionRegistryValue $script:ServiceKey 'Start').data
    $start = if ($type -eq '2') {
        if ((Get-ProvisionRegistryValue $script:ServiceKey 'DelayedAutostart').data -eq '1') { 'delayed-auto' } else { 'auto' }
    } elseif ($type -eq '3') {
        'demand'
    } elseif ($type -eq '4') {
        'disabled'
    } else {
        Stop-Provision 1 "不認得 sshd 的啟動類型：$type"
    }
    return [pscustomobject]@{ exists = $true; start = $start; running = [string]$service.Status -eq 'Running' }
}

# 經由服務管理員設定；直接寫登錄要到重開機才生效
function Set-OpensshServiceStart {
    param([string]$Start)
    $null = Invoke-ProvisionCommand 'sc.exe' @('config', 'sshd', 'start=', $Start)
}

function Start-OpensshService {
    Start-Service -Name 'sshd' -ErrorAction Stop
    (Get-Service -Name 'sshd' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(60))
}

function Stop-OpensshService {
    Stop-Service -Name 'sshd' -Force -ErrorAction Stop
    (Get-Service -Name 'sshd' -ErrorAction Stop).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
}

function Restore-OpensshService {
    param([object]$Wanted)
    $now = Get-OpensshService
    if ($Wanted.running -and -not $now.running) {
        # 停用的服務不能啟動；先改成手動，啟動後再設回原本的類型
        if ($now.start -eq 'disabled') { Set-OpensshServiceStart 'demand' }
        Start-OpensshService
    }
    if ((Get-OpensshService).start -ne $Wanted.start) { Set-OpensshServiceStart $Wanted.start }
    if (-not $Wanted.running -and $now.running) { Stop-OpensshService }
}

# ---- 防火牆規則 ----

# 不用 -Name 查詢：找不到與防火牆服務無法使用都是錯誤，不能都當成「沒有規則」
function Find-OpensshRule {
    Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object { $_.Name -eq $script:RuleName }
}

# enabled 與 profiles 可以設回；other 列出其他與本專案的規則不同的地方
function Get-OpensshRule {
    $rules = @(Find-OpensshRule)
    if ($rules.Count -eq 0) { return [pscustomobject]@{ exists = $false; enabled = $false; profiles = ''; other = @() } }
    $rule = $rules[0]
    $port = $rule | Get-NetFirewallPortFilter -ErrorAction Stop
    $address = $rule | Get-NetFirewallAddressFilter -ErrorAction Stop
    $application = $rule | Get-NetFirewallApplicationFilter -ErrorAction Stop
    $service = $rule | Get-NetFirewallServiceFilter -ErrorAction Stop
    $interface = $rule | Get-NetFirewallInterfaceTypeFilter -ErrorAction Stop
    $security = $rule | Get-NetFirewallSecurityFilter -ErrorAction Stop
    $checks = @(
        , @('Direction', $rule.Direction, 'Inbound')
        , @('Action', $rule.Action, 'Allow')
        , @('Protocol', $port.Protocol, 'TCP')
        , @('LocalPort', $port.LocalPort, '22')
        , @('RemotePort', $port.RemotePort, 'Any')
        , @('LocalAddress', $address.LocalAddress, 'Any')
        , @('RemoteAddress', $address.RemoteAddress, 'Any')
        , @('Program', $application.Program, 'Any')
        , @('Service', $service.Service, 'Any')
        , @('InterfaceType', $interface.InterfaceType, 'Any')
        , @('Authentication', $security.Authentication, 'NotRequired')
    )
    $other = @($checks | Where-Object { (@($_[1]) -join ',') -ne $_[2] } | ForEach-Object { $_[0] })
    return [pscustomobject]@{
        exists = $true; enabled = [string]$rule.Enabled -eq 'True'; profiles = [string]$rule.Profile; other = $other
    }
}

function Remove-OpensshRule {
    Find-OpensshRule | Remove-NetFirewallRule -ErrorAction Stop
}

function Set-OpensshRule {
    param([bool]$Enabled, [string]$Profiles)
    $now = Get-OpensshRule
    $values = @{ Enabled = [string]$Enabled; Profile = @($Profiles -split ',\s*'); ErrorAction = 'Stop' }
    if ($now.exists -and $now.other.Count -eq 0) {
        if ($now.enabled -ne $Enabled -or $now.profiles -ne $Profiles) {
            Find-OpensshRule | Set-NetFirewallRule @values
        }
        return
    }
    if ($now.exists) { Remove-OpensshRule }
    $null = New-NetFirewallRule -PolicyStore PersistentStore -Name $script:RuleName `
        -DisplayName 'provision OpenSSH (TCP 22)' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 22 @values
}

# ---- 以排程工作還原 ----

# 還原行程的輸出沒有人看得到，所以同時留給前景轉印
function Write-OpensshNote {
    param([string]$Text)
    Write-ProvisionLine $Text
    if ($env:PROVISION_DIRECT_RESTORE -ceq '1' -and $env:PROVISION_RESULT_FILE) {
        [IO.File]::AppendAllText("${env:PROVISION_RESULT_FILE}.notes", "$Text`n", $ProvisionUtf8)
    }
}

function Get-OpensshTask {
    Get-ScheduledTask -TaskPath '\' -TaskName $script:TaskName -ErrorAction SilentlyContinue
}

# 工作有兩個依序執行的動作：還原、清理。清理不依賴前景，連線中斷後仍會執行。
# 有結果檔時最多等前景 60 秒讀取並刪除目錄，之後自行刪除，最後註銷工作。
# 重開機或超過時限而沒有執行清理時，工作沒有觸發程序，不會再執行；下次還原會先移除它
function New-OpensshCleanupAction {
    param([object]$Job)
    $command = @(
        "`$directory = '$($Job.Directory.Replace("'", "''"))'"
        "`$result = '$($Job.ResultFile.Replace("'", "''"))'"
        'for ($i = 0; $i -lt 60 -and [IO.File]::Exists($result); $i++) { Start-Sleep -Seconds 1 }'
        'try { if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory, $true) } }'
        "finally { Unregister-ScheduledTask -TaskPath '\' -TaskName '$script:TaskName' -Confirm:`$false }"
    ) -join "`n"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    return New-ScheduledTaskAction -Execute $Job.Execute `
        -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
}

function Start-OpensshRestoreTask {
    param([object]$Job)
    $actions = @(
        New-ScheduledTaskAction -Execute $Job.Execute -Argument $Job.Arguments
        New-OpensshCleanupAction $Job
    )
    $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::FromMinutes($script:TaskMinutes)) -MultipleInstances IgnoreNew
    $null = Register-ScheduledTask -TaskPath '\' -TaskName $script:TaskName -Action $actions -Principal $principal `
        -Settings $settings -ErrorAction Stop
    Start-ScheduledTask -TaskPath '\' -TaskName $script:TaskName -ErrorAction Stop
}

function Wait-OpensshRestoreTask {
    param([object]$Job)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $idle = 0
    while (-not [IO.File]::Exists($Job.ResultFile)) {
        # 剛啟動時狀態可能還不是 Running，所以連續 10 次才算已結束
        $task = Get-OpensshTask
        $active = $null -ne $task -and @('Running', 'Queued') -contains [string]$task.State
        $idle = if ($active) { 0 } else { $idle + 1 }
        if ($idle -ge 10) { Stop-Provision 1 "排程工作 $script:TaskName 已結束，但沒有回報結果；可以再次還原" }
        if ($watch.Elapsed.TotalMinutes -ge $script:WaitMinutes) {
            Stop-Provision 1 "等待 $script:WaitMinutes 分鐘仍沒有結果；排程工作 $script:TaskName 可能還在執行，請稍後再次還原以確認"
        }
        Start-Sleep -Seconds 1
    }
}

function Invoke-OpensshRestoreTask {
    param([object]$Run)
    $task = Get-OpensshTask
    if ($null -ne $task) {
        if (@('Running', 'Queued') -contains [string]$task.State) {
            Stop-Provision 1 "另一個還原正在執行（排程工作 $script:TaskName），請稍後再試"
        }
        $task | Unregister-ScheduledTask -Confirm:$false -ErrorAction Stop
    }
    $job = New-ProvisionRestoreJob $Run
    try {
        Start-OpensshRestoreTask $job
    } catch {
        $reason = Get-ProvisionErrorText $_.Exception
        Get-OpensshTask | Unregister-ScheduledTask -Confirm:$false -ErrorAction SilentlyContinue
        [IO.Directory]::Delete($job.Directory, $true)
        Stop-Provision 1 "無法以排程工作還原：$reason"
    }
    Write-ProvisionLine '還原由排程工作執行；經由 SSH 執行時連線可能中斷，還原仍會完成'
    Wait-OpensshRestoreTask $job

    $outcome = Read-ProvisionResult $job.ResultFile
    $notes = "$($job.ResultFile).notes"
    if ([IO.File]::Exists($notes)) {
        foreach ($line in [IO.File]::ReadAllLines($notes, $ProvisionUtf8)) { Write-ProvisionLine $line }
    }
    try {
        [IO.Directory]::Delete($job.Directory, $true)
    } catch {
        Write-ProvisionWarning "無法刪除 $($job.Directory)，由排程工作清理"
    }
    # 清理動作發現結果檔消失後就會註銷工作
    for ($i = 0; $i -lt 90 -and $null -ne (Get-OpensshTask); $i++) { Start-Sleep -Seconds 1 }
    if ($null -ne (Get-OpensshTask)) { Write-ProvisionWarning "排程工作 $script:TaskName 還沒有刪除；它不會自行再執行" }
    if ($null -eq $outcome) { Stop-Provision 1 '還原的結果檔內容不正確' }

    $data = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'ssh'
    if ($outcome.result -ceq '成功' -and [IO.Directory]::Exists($data)) {
        Write-ProvisionLine "保留 $data；裡面可能有使用者放入的金鑰與設定，不需要時請自行刪除"
    }
    return $outcome
}

Invoke-ProvisionItem -Name 'openssh' -Action $Action -Version $Version `
    -ReadOriginal {
        $rule = Get-OpensshRule
        [ordered]@{
            installed = @(Get-OpensshCapability | Where-Object { Test-OpensshPresent $_.state } | ForEach-Object { $_.name })
            service   = Get-OpensshService
            rule      = [ordered]@{ exists = $rule.exists; enabled = $rule.enabled; profiles = $rule.profiles }
        }
    } `
    -TestApplied {
        foreach ($capability in @(Get-OpensshCapability)) {
            if ($capability.state -ne 'Installed') { "$($capability.name) 的狀態是 $($capability.state)" }
        }
        $service = Get-OpensshService
        if (-not $service.exists) {
            'sshd 服務不存在'
        } else {
            # 延遲的自動啟動也是自動啟動，保留使用者的選擇
            if (@('auto', 'delayed-auto') -notcontains $service.start) { "sshd 的啟動類型是 $($service.start)" }
            if (-not $service.running) { 'sshd 沒有執行' }
        }
        $rule = Get-OpensshRule
        if (-not $rule.exists) {
            "沒有防火牆規則 $script:RuleName"
        } elseif (-not $rule.enabled -or $rule.profiles -ne 'Any' -or $rule.other.Count -gt 0) {
            "防火牆規則 $script:RuleName 的內容不符"
        }
    } `
    -Prepare {
        # 第一次套用前就有同名規則時，只有能完整設回的才接手；套用後才被改動的規則則直接修正
        $rule = Get-OpensshRule
        if ($rule.other.Count -gt 0 -and -not (Read-ProvisionState).Active) {
            Stop-Provision 1 "已有同名的防火牆規則 $script:RuleName，而且 $($rule.other -join '、') 不同，無法在還原時設回；請先檢查並移除它"
        }
    } `
    -Apply {
        param($original, $prepared)
        # 先安裝能力：失敗時服務與防火牆都還沒有改動
        foreach ($capability in @(Get-OpensshCapability)) {
            if (-not (Test-OpensshPresent $capability.state)) { Install-OpensshCapability $capability.name $original }
        }
        $pending = @(Get-OpensshCapability | Where-Object { $_.state -eq 'InstallPending' } | ForEach-Object { $_.name })
        if ($pending.Count -gt 0) {
            Stop-Provision 1 "$($pending -join '、') 的狀態是 InstallPending，Windows 要重開機才會完成安裝；重開機後請再套用一次"
        }
        $service = Get-OpensshService
        if (-not $service.exists) { Stop-Provision 1 '安裝後沒有 sshd 服務' }
        if (@('auto', 'delayed-auto') -notcontains $service.start) { Set-OpensshServiceStart 'auto' }
        if (-not $service.running) { Start-OpensshService }
        Set-OpensshRule $true 'Any'
    } `
    -Restore {
        param($original, $isDefault)
        if ($original.rule.exists) {
            Set-OpensshRule $original.rule.enabled $original.rule.profiles
        } else {
            Remove-OpensshRule
        }
        $installed = @(Get-ProvisionInstalled)
        $service = Get-OpensshService
        if (@($installed -like 'OpenSSH.Server~*').Count -gt 0) {
            # 之後會移除，只要先停止
            if ($service.running) { Stop-OpensshService }
        } elseif ($original.service.exists -and $service.exists) {
            Restore-OpensshService $original.service
        } elseif ($original.service.exists) {
            Write-OpensshNote 'sshd 在套用後已被移除，略過它的啟動類型與執行狀態'
        } elseif ($service.exists) {
            Write-OpensshNote '無法確定 OpenSSH Server 由本專案安裝，保留它與目前的服務狀態'
        }
        foreach ($name in $installed) {
            if (Test-OpensshPresent (Get-OpensshCapabilityState $name)) {
                $null = Remove-WindowsCapability -Online -Name $name -ErrorAction Stop
            }
            if ((Get-OpensshCapabilityState $name) -eq 'UninstallPending') {
                Write-OpensshNote "$name 的狀態是 UninstallPending，Windows 會在下次重開機時完成移除"
            }
        }
    } `
    -TestRestored {
        param($original, $isDefault)
        $rule = Get-OpensshRule
        $wanted = $original.rule
        if ($rule.exists -ne $wanted.exists) {
            "防火牆規則 $script:RuleName 是否存在與原值不同"
        } elseif ($rule.exists -and ($rule.enabled -ne $wanted.enabled -or $rule.profiles -ne $wanted.profiles -or $rule.other.Count -gt 0)) {
            "防火牆規則 $script:RuleName 的內容與原值不同"
        }
        $installed = @(Get-ProvisionInstalled)
        # UninstallPending 已排定移除，Staged 只留下安裝來源，兩者都算已移除；是否會出現這些狀態待實機確認
        foreach ($name in $installed) {
            if (Test-OpensshPresent (Get-OpensshCapabilityState $name)) { "$name 還沒有移除" }
        }
        $service = Get-OpensshService
        $ownServer = @($installed -like 'OpenSSH.Server~*').Count -gt 0
        if (-not $ownServer -and $original.service.exists -and $service.exists) {
            if ($service.start -ne $original.service.start) { 'sshd 的啟動類型與原值不同' }
            if ($service.running -ne $original.service.running) { 'sshd 的執行狀態與原值不同' }
        }
    } `
    -GetDefault {
        param($platform)
        if ($script:OpensshDefaults.ContainsKey($platform)) { $script:OpensshDefaults[$platform] }
    } `
    -RestoreRunner {
        param($run)
        Invoke-OpensshRestoreTask $run
    }
