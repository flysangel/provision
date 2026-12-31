# 讀回 accounts 在預設清單（只有 bigred）下的狀態；不改動系統，不使用共用區段。
# 不輸出密碼、密碼的變更時間、SID 與工作階段編號
param([ValidateSet('applied')][string]$Expect)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$ruleName = 'provision-rdp-accounts'
$taskName = 'provision-password-reminder'
$passwordKey = 'SOFTWARE\provision-password'
$directory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision'
$machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
    [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
$state = @{}

# 型別與內容；機碼或值不存在時型別是 missing
function Read-Value {
    param([string]$Path, [string]$Name)
    $result = [pscustomobject]@{ Kind = 'missing'; Data = '' }
    $key = $machine.OpenSubKey($Path)
    if ($null -eq $key) { return $result }
    try {
        if ($key.GetValueNames() -contains $Name) {
            $result.Kind = [string]$key.GetValueKind($Name)
            $result.Data = [string]$key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }
    } finally {
        $key.Dispose()
    }
    return $result
}

function Join-Name {
    param([string[]]$Names = @())
    [string[]]$sorted = @($Names)
    [Array]::Sort($sorted, [StringComparer]::Ordinal)
    return $sorted -join ','
}

$users = @(Get-LocalUser -ErrorAction Stop)

# 群組內的本機帳號。不用 Get-LocalGroupMember：群組內有已刪除帳號的 SID 時它會失敗
function Get-MemberName {
    param([string]$GroupSid)
    $name = (Get-LocalGroup -SID $GroupSid -ErrorAction Stop).Name
    $group = [ADSI]"WinNT://$([Environment]::MachineName)/$name,group"
    $sids = @(foreach ($member in @($group.psbase.Invoke('Members'))) {
            $bytes = [byte[]]$member.GetType().InvokeMember('objectSid', 'GetProperty', $null, $member, $null)
            [Security.Principal.SecurityIdentifier]::new($bytes, 0).Value
        })
    $users | Where-Object { $sids -contains $_.SID.Value } | ForEach-Object { $_.Name }
}

$administrators = @(Get-MemberName 'S-1-5-32-544')
$remoteUsers = @(Get-MemberName 'S-1-5-32-555')
$state['accounts.names'] = Join-Name @($users | ForEach-Object { $_.Name })
$state['accounts.enabled'] = Join-Name @($users | Where-Object { $_.Enabled } | ForEach-Object { $_.Name })
$state['group.administrators'] = Join-Name $administrators
$state['group.remote-desktop-users'] = Join-Name $remoteUsers

$bigred = @($users | Where-Object { $_.Name -eq 'bigred' })
$state['bigred.exists'] = [string]($bigred.Count -gt 0)
$state['bigred.is-default'] = 'missing'
if ($bigred.Count -gt 0) {
    $flag = Read-Value "$passwordKey\$($bigred[0].SID.Value)" 'IsDefault'
    if ($flag.Kind -ne 'missing') { $state['bigred.is-default'] = $flag.Data }
}
$key = $machine.OpenSubKey($passwordKey)
$state['password-key.exists'] = [string]($null -ne $key)
if ($null -ne $key) { $key.Dispose() }

$deny = Read-Value 'SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections'
$state['rdp.deny'] = if ($deny.Kind -eq 'missing') { 'missing' } else { $deny.Data }
$rules = @(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object { $_.Name -eq $ruleName })
$state['rule.exists'] = [string]($rules.Count -gt 0)
if ($rules.Count -gt 0) {
    $port = $rules[0] | Get-NetFirewallPortFilter -ErrorAction Stop
    $state['rule.action'] = [string]$rules[0].Action
    $state['rule.direction'] = [string]$rules[0].Direction
    $state['rule.enabled'] = [string]$rules[0].Enabled
    $state['rule.local-port'] = @($port.LocalPort) -join ','
    $state['rule.profile'] = [string]$rules[0].Profile
    $state['rule.protocol'] = [string]$port.Protocol
}

$task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
$state['task.exists'] = [string]($null -ne $task)
if ($null -ne $task) { $state['task.enabled'] = [string]$task.Settings.Enabled }
foreach ($kind in 'ps1', 'cmd') {
    $state["program.$kind"] = [string][IO.File]::Exists((Join-Path $directory "password-reminder.$kind"))
}
$autoRun = Read-Value 'SOFTWARE\Microsoft\Command Processor' 'AutoRun'
$state['autorun.kind'] = $autoRun.Kind
$state['autorun.data'] = $autoRun.Data

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $rdpPort = Read-Value 'SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'PortNumber'
    $expected = [ordered]@{
        'bigred.exists'       = 'True'
        'password-key.exists' = 'True'
        'program.cmd'         = 'True'
        'program.ps1'         = 'True'
        'rdp.deny'            = '0'
        'rule.exists'         = 'True'
        'rule.action'         = 'Allow'
        'rule.direction'      = 'Inbound'
        'rule.enabled'        = 'True'
        'rule.local-port'     = $rdpPort.Data
        'rule.profile'        = 'Any'
        'rule.protocol'       = 'TCP'
        'task.enabled'        = 'True'
        'task.exists'         = 'True'
    }
    $unmet = @($expected.Keys | Where-Object { [string]$state[$_] -ne $expected[$_] })
    if ($bigred.Count -eq 0 -or -not $bigred[0].Enabled) { $unmet += 'accounts.enabled' }
    if ($administrators -notcontains 'bigred') { $unmet += 'group.administrators' }
    if ($remoteUsers -notcontains 'bigred') { $unmet += 'group.remote-desktop-users' }
    # 既有的 bigred 可能使用自己的密碼，所以只要求已判斷過
    if (@('0', '1') -notcontains $state['bigred.is-default']) { $unmet += 'bigred.is-default' }
    if (@('String', 'ExpandString') -notcontains $autoRun.Kind -or $autoRun.Data -notlike '*password-reminder.cmd*') { $unmet += 'autorun.data' }
    # 還原不停止服務，所以它的狀態不列入 state 行
    if ([string](Get-Service -Name 'TermService' -ErrorAction Stop).Status -ne 'Running') { $unmet += 'TermService' }
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
