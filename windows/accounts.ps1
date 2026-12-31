# provision:summary 建立可遠端登入的帳號
# provision:reboot no
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end
# provision:remote-desktop begin
# provision:remote-desktop end

# 帳號清單、密碼與提醒的規則見 specs/007-windows-accounts-rdp 的 data-model.md 與 contracts/scripts.md。
# 密碼只由環境變數讀入，MUST NOT 出現在命令列、輸出、例外訊息、清單與任何記錄；公開的預設值除外

# 公開的預設值，不是機密
$AccountsDefaultPassword = 'Provision-2026'
$AccountsAdminGroup = 'S-1-5-32-544'
$AccountsRemoteGroup = 'S-1-5-32-555'
$AccountsPasswordKey = 'HKLM\SOFTWARE\provision-password'
$AccountsCommandKey = 'HKLM\SOFTWARE\Microsoft\Command Processor'
$AccountsProfileKey = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
$AccountsTask = 'provision-password-reminder'
# 不使用環境變數的值，它可由呼叫者改變。這個目錄與其他項目共用
$AccountsDirectory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision'
# 已量測記錄遺失時的預設值的系統（research.md「實測：原始值」）；四個系統都相同
$AccountsPlatforms = @('windows-server-2022', 'windows-server-2025', 'windows-10-22h2', 'windows-11-24h2')

# 這次執行的輸入；AccountsList 在全部檢查通過後才設定
$AccountsList = $null
$AccountsPasswords = @{}
# 這次已設定帶入密碼的帳號名稱
$AccountsPasswordDone = @{}

# 腳本與提醒的小程式都使用；只能用 C# 5，而且不能含單引號
$AccountsNative = @'
[DllImport("netapi32.dll")]
private static extern int NetUserModalsGet(IntPtr server, int level, out IntPtr buffer);

[DllImport("netapi32.dll", CharSet = CharSet.Unicode)]
private static extern int NetLocalGroupGetMembers(IntPtr server, string group, int level, out IntPtr buffer, int preferred, out int read, out int total, IntPtr resume);

[DllImport("netapi32.dll")]
private static extern int NetApiBufferFree(IntPtr buffer);

[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
private static extern bool LogonUser(string user, string domain, string password, int type, int provider, out IntPtr token);

[DllImport("kernel32.dll")]
private static extern bool CloseHandle(IntPtr handle);

private static int ReadModal(int level, int offset)
{
    IntPtr buffer;
    int code = NetUserModalsGet(IntPtr.Zero, level, out buffer);
    if (code != 0) throw new System.ComponentModel.Win32Exception(code);
    try { return Marshal.ReadInt32(buffer, offset); }
    finally { NetApiBufferFree(buffer); }
}

public static int GetMinimumPasswordLength() { return ReadModal(0, 0); }

// 0 means accounts are never locked out
public static int GetLockoutThreshold() { return ReadModal(3, 8); }

// Includes SIDs that no longer resolve to an account
public static string[] GetGroupMembers(string group)
{
    IntPtr buffer;
    int read;
    int total;
    int code = NetLocalGroupGetMembers(IntPtr.Zero, group, 0, out buffer, -1, out read, out total, IntPtr.Zero);
    if (code != 0) throw new System.ComponentModel.Win32Exception(code);
    try
    {
        string[] result = new string[read];
        for (int i = 0; i < read; i++)
        {
            result[i] = new System.Security.Principal.SecurityIdentifier(Marshal.ReadIntPtr(buffer, i * IntPtr.Size)).Value;
        }
        return result;
    }
    finally { NetApiBufferFree(buffer); }
}

// 1: correct, 0: wrong, -1: unknown. A wrong password adds one failed attempt
public static int CheckPassword(string user, string password)
{
    IntPtr token;
    // LOGON32_LOGON_NETWORK, LOGON32_PROVIDER_DEFAULT
    if (LogonUser(user, ".", password, 3, 0, out token))
    {
        CloseHandle(token);
        return 1;
    }
    switch (Marshal.GetLastWin32Error())
    {
        case 1326:
            return 0;
        // The password is correct, but the account is restricted
        case 1327:
        case 1328:
        case 1329:
        case 1330:
        case 1331:
        case 1385:
        case 1793:
        case 1907:
            return 1;
        default:
            return -1;
    }
}
'@

# 由登入的使用者以自己的身分執行。沒有參數時顯示視窗；-Terminal 用於 SSH。
# 每一行 MUST NOT 以單引號接 @ 開頭，否則這個字串會提早結束
$AccountsReminderSource = @'
# 由 provision 的 accounts.ps1 寫入，還原時刪除。仍使用公開的預設密碼時，提醒目前登入的使用者
param([switch]$Terminal)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# 公開的預設值，不是機密
$DefaultPassword = '@PASSWORD@'

# 機碼不存在時是 $null
function Get-ReminderRecord {
    param([string]$Hive, [string]$Path, [string]$TimeName, [string]$FlagName)
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]$Hive, [Microsoft.Win32.RegistryView]::Registry64)
    $key = $base.OpenSubKey($Path)
    if ($null -eq $key) { return $null }
    try {
        $time = [string]$key.GetValue($TimeName, '')
        $flag = [string]$key.GetValue($FlagName, '')
    } finally {
        $key.Dispose()
    }
    return [pscustomobject]@{ Time = $time; IsDefault = $flag -eq '1' }
}

function Set-ReminderValue {
    param([string]$Name, [object]$Value)
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\provision')
    try {
        $key.SetValue($Name, $Value)
    } finally {
        $key.Dispose()
    }
}

# 判斷的順序與 accounts.ps1 相同
function Test-ReminderDefault {
    param([object]$User, [object]$Machine)
    $time = '0'
    if ($null -ne $User.PasswordLastSet) { $time = [string]([DateTime]$User.PasswordLastSet).ToUniversalTime().Ticks }
    if ($Machine.Time -ceq $time) { return $Machine.IsDefault }
    $own = Get-ReminderRecord 'CurrentUser' 'Software\provision' 'PasswordChecked' 'PasswordIsDefault'
    if ($null -ne $own -and $own.Time -ceq $time) { return $own.IsDefault }

    Add-Type -Namespace Provision -Name Accounts -MemberDefinition '@NATIVE@'
    try {
        $threshold = [Provision.Accounts]::GetLockoutThreshold()
    } catch {
        return $false
    }
    if ($threshold -ge 1 -and $threshold -le 4) { return $false }
    $result = [Provision.Accounts]::CheckPassword($User.Name, $DefaultPassword)
    if ($result -lt 0) { return $false }
    # 先寫結果再寫時間：時間相符時，結果一定是這個密碼的
    Set-ReminderValue 'PasswordIsDefault' ([int]$result)
    Set-ReminderValue 'PasswordChecked' $time
    return $result -eq 1
}

# 登入與連線可能同時觸發；依序判斷，同一個密碼才不會驗證兩次
function Invoke-ReminderCheck {
    param([object]$User, [object]$Machine)
    $mutex = $null
    $owned = $false
    try {
        try {
            $mutex = [Threading.Mutex]::new($false, "Global\provision-password-reminder-$($User.SID.Value)")
            $owned = $mutex.WaitOne(60000)
        } catch {
            # 前一個行程沒有釋放時仍會取得；無法建立時照常判斷
            $owned = $_.Exception.GetBaseException() -is [Threading.AbandonedMutexException]
        }
        return Test-ReminderDefault $User $Machine
    } finally {
        if ($owned) { $mutex.ReleaseMutex() }
        if ($null -ne $mutex) { $mutex.Dispose() }
    }
}

function Show-ReminderWindow {
    param([string]$Text)
    $program = Join-Path ([Environment]::SystemDirectory) 'msg.exe'
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        # 沒有 /W，所以不等待使用者關閉
        $null = & $program $session '/TIME:600' $Text
        if ($LASTEXITCODE -eq 0) { return $true }
        Start-Sleep -Seconds 3
    }
    return $false
}

function Invoke-Reminder {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    # 沒有機器層級的紀錄表示不在清單中
    $machine = Get-ReminderRecord 'LocalMachine' "@KEY@\$sid" 'Checked' 'IsDefault'
    if ($null -eq $machine) { return }
    $user = Get-LocalUser -SID $sid
    if (-not (Invoke-ReminderCheck $user $machine)) { return }

    $chinese = "帳號 $($user.Name) 目前使用公開的預設密碼，請立即更改。"
    $english = "Account $($user.Name) is using the public default password. Change it now."
    if ($Terminal) {
        Write-Host $chinese
        Write-Host '更改方式：以遠端桌面登入後按 Ctrl+Alt+End，再選擇變更密碼；系統管理員也可執行 net user <帳號> *'
        Write-Host $english
        Write-Host 'How: sign in with Remote Desktop, press Ctrl+Alt+End and choose Change a password; administrators can also run net user <account> *'
        $shown = $true
    } else {
        # msg.exe 的訊息可能有 255 個字元的上限（待確認），所以保持簡短
        $text = "$chinese 按 Ctrl+Alt+End（本機是 Ctrl+Alt+Del）變更密碼。 " +
            "$english Press Ctrl+Alt+End (Ctrl+Alt+Del locally)."
        $shown = Show-ReminderWindow $text
    }
    if ($shown) { Set-ReminderValue 'RemindedAt' ([string][DateTime]::UtcNow.Ticks) }
}

try {
    Invoke-Reminder
} catch {
    # 任何失敗都不影響登入
    $null = $_
}
exit 0
'@

# 只能含 ASCII。每行以 @ 開頭，不改變使用者的 echo 狀態
$AccountsReminderCommand = @(
    '@"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0password-reminder.ps1" -Terminal <nul'
    '@exit /b 0'
    ''
) -join "`r`n"

# ---- 清單與密碼的輸入 ----

# 只檢查格式；輸出 Name 與 Groups（名稱或 SID）。訊息不含不認得的欄位的值
function ConvertFrom-AccountsList {
    param([string]$Text)
    if ($Text -eq '') {
        [pscustomobject]@{ Name = 'bigred'; Groups = [string[]]@($script:AccountsAdminGroup) }
        return
    }
    $value = $null
    try {
        $value = ConvertFrom-Json -InputObject $Text
    } catch {
        # 原本的例外訊息可能含有整份內容
        Stop-Provision 2 'PROVISION_ACCOUNTS 不是有效的 JSON'
    }
    if ($value -isnot [array] -or $value.Count -lt 1 -or $value.Count -gt 50) {
        Stop-Provision 2 'PROVISION_ACCOUNTS 必須是 1 到 50 筆的 JSON 陣列'
    }
    $seen = @{}
    for ($index = 0; $index -lt $value.Count; $index++) {
        $where = "PROVISION_ACCOUNTS 第 $($index + 1) 筆"
        $entry = $value[$index]
        if ($entry -isnot [Management.Automation.PSCustomObject]) { Stop-Provision 2 "${where}必須是物件" }
        foreach ($property in $entry.PSObject.Properties) {
            if (@('name', 'groups') -cnotcontains $property.Name) {
                Stop-Provision 2 "${where}有不認得的欄位 $($property.Name)；密碼只能以環境變數帶入"
            }
        }
        foreach ($field in 'name', 'groups') {
            if ($null -eq $entry.PSObject.Properties[$field]) { Stop-Provision 2 "${where}缺少 $field" }
        }
        $name = $entry.PSObject.Properties['name'].Value
        if ($name -isnot [string] -or $name -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._-]{0,19}\z' -or $name.EndsWith('.')) {
            Stop-Provision 2 "${where}的 name 不正確：1 到 20 個英文字母、數字或 . _ -，以字母或數字開頭，結尾不是 ."
        }
        if ($seen.ContainsKey($name)) { Stop-Provision 2 "${where}的 name 重複：$name" }
        $seen[$name] = $true
        $groups = $entry.PSObject.Properties['groups'].Value
        if ($groups -isnot [array]) { Stop-Provision 2 "${where}的 groups 必須是陣列" }
        foreach ($group in $groups) {
            if ($group -isnot [string] -or $group.Trim() -eq '') { Stop-Provision 2 "${where}的 groups 必須是群組名稱或 SID" }
        }
        [pscustomobject]@{ Name = $name; Groups = [string[]]@($groups) }
    }
}

# 全部本機群組的 Name 與 Sid
function Get-AccountsLocalGroup {
    Get-LocalGroup -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Sid = $_.SID.Value } }
}

# 把群組換成 SID 並加上 Remote Desktop Users；群組不存在時停止
function Resolve-AccountsList {
    param([object[]]$Accounts)
    $known = @(Get-AccountsLocalGroup)
    $number = 0
    foreach ($account in $Accounts) {
        $number++
        $where = "PROVISION_ACCOUNTS 第 $number 筆"
        if ($account.Name -eq [Environment]::MachineName) { Stop-Provision 2 "${where}的 name 與電腦同名：$($account.Name)" }
        if (@($known | Where-Object { $_.Name -eq $account.Name }).Count -gt 0) {
            Stop-Provision 2 "${where}的 name 與本機群組同名：$($account.Name)"
        }
        $sids = @()
        foreach ($group in $account.Groups) {
            $found = @($known | Where-Object { $_.Sid -eq $group -or $_.Name -eq $group })
            if ($found.Count -eq 0) { Stop-Provision 2 "${where}的群組不存在：$group" }
            if ($sids -contains $found[0].Sid) { Stop-Provision 2 "${where}的群組重複：$group" }
            $sids += $found[0].Sid
        }
        if ($sids -notcontains $script:AccountsRemoteGroup) { $sids += $script:AccountsRemoteGroup }
        [pscustomobject]@{ Name = $account.Name; Groups = [string[]]$sids }
    }
}

# 帳號名稱對應到帶入的密碼；訊息只含變數的名稱
function Get-AccountsSuppliedPassword {
    param([string[]]$Names)
    $variables = [Environment]::GetEnvironmentVariables()
    $result = @{}
    foreach ($variable in @($variables.Keys)) {
        if ($variable -notmatch '\APROVISION_(.*)_PASSWORD\z') { continue }
        $name = $Matches[1]
        if ($Names -notcontains $name) { Stop-Provision 2 "環境變數 $variable 的帳號不在清單內" }
        if ([string]$variables[$variable] -eq '') { Stop-Provision 2 "環境變數 $variable 是空的" }
        $result[$name] = [string]$variables[$variable]
    }
    return $result
}

# ---- 帳號、群組與系統的規則 ----

function Initialize-AccountsNative {
    if ($null -ne ('Provision.Accounts' -as [type])) { return }
    # 編譯時的暫存檔放在受保護的目錄；使用者自己的暫存目錄可由未提升權限的程式更換內容
    $temp = Get-ProvisionTemp
    $saved = @{ TEMP = $env:TEMP; TMP = $env:TMP }
    try {
        $env:TEMP = $temp
        $env:TMP = $temp
        Add-Type -Namespace Provision -Name Accounts -MemberDefinition $script:AccountsNative -ErrorAction Stop
    } finally {
        $env:TEMP = $saved.TEMP
        $env:TMP = $saved.TMP
    }
}

# 列出全部再篩選：找不到與無法讀取不會混在一起
function Get-AccountsUser {
    Get-LocalUser -ErrorAction Stop
}

function Find-AccountsUser {
    param([string]$Name)
    Get-AccountsUser | Where-Object { $_.Name -eq $Name }
}

# 不用 Get-LocalGroupMember：群組內有已刪除帳號的 SID 時它會失敗。輸出 SID；群組不存在時不輸出
function Get-AccountsGroupMember {
    param([string]$GroupSid)
    $groups = @(Get-AccountsLocalGroup | Where-Object { $_.Sid -eq $GroupSid })
    if ($groups.Count -eq 0) { return }
    Initialize-AccountsNative
    [Provision.Accounts]::GetGroupMembers($groups[0].Name)
}

function Test-AccountsComplexity {
    $file = Join-Path (Get-ProvisionTemp) 'security-policy.inf'
    $null = Invoke-ProvisionCommand 'secedit.exe' @('/export', '/cfg', $file, '/areas', 'SECURITYPOLICY')
    $match = [regex]::Match([IO.File]::ReadAllText($file), '(?m)^\s*PasswordComplexity\s*=\s*(\d+)')
    if (-not $match.Success) { Stop-Provision 1 '無法讀取這台機器的密碼複雜性規則' }
    return $match.Groups[1].Value -ne '0'
}

function Get-AccountsPasswordPolicy {
    Initialize-AccountsNative
    return [pscustomobject]@{
        MinimumLength = [Provision.Accounts]::GetMinimumPasswordLength(); Complexity = Test-AccountsComplexity
    }
}

# 不符合規則的原因，符合時是空字串；只包含能事先判斷的規則，其他由 Windows 在設定時判斷
function Get-AccountsPasswordProblem {
    param([string]$Name, [string]$Password, [object]$Policy)
    if ($Password.Length -lt $Policy.MinimumLength) { return "少於 $($Policy.MinimumLength) 個字元" }
    if (-not $Policy.Complexity) { return '' }
    $kinds = @{}
    foreach ($char in $Password.ToCharArray()) {
        # Windows 把沒有大小寫的文字（例如中文）算成另一種
        $kind = if ([char]::IsUpper($char)) {
            'upper'
        } elseif ([char]::IsLower($char)) {
            'lower'
        } elseif ([char]::IsDigit($char)) {
            'digit'
        } elseif ([char]::IsLetter($char)) {
            'letter'
        } else {
            'other'
        }
        $kinds[$kind] = $true
    }
    if ($kinds.Count -lt 3) { return '大寫、小寫、數字與符號至少要有三種' }
    if ($Name.Length -ge 3 -and $Password.IndexOf($Name, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return '不可含有帳號名稱' }
    return ''
}

# 讀取並檢查全部輸入，都通過才設定 AccountsList；這時還沒有改動系統。第二次呼叫時不做事
function Initialize-AccountsInput {
    if ($null -ne $script:AccountsList) { return }
    $parsed = @(ConvertFrom-AccountsList ([string]$env:PROVISION_ACCOUNTS))
    $passwords = Get-AccountsSuppliedPassword @($parsed | ForEach-Object { $_.Name })
    $list = @(Resolve-AccountsList $parsed)

    Assert-ProvisionRemoteDesktopAllowed
    $policy = $null
    foreach ($account in $list) {
        $name = $account.Name
        $users = @(Find-AccountsUser $name)
        if ($users.Count -gt 0 -and -not $users[0].Enabled) {
            Stop-Provision 1 "帳號 $name 已停用，不自動啟用；請先啟用它，或從清單移除"
        }
        $supplied = $passwords.ContainsKey($name)
        if ($users.Count -gt 0 -and -not $supplied) { continue }
        if ($null -eq $policy) { $policy = Get-AccountsPasswordPolicy }
        $password = if ($supplied) { $passwords[$name] } else { $script:AccountsDefaultPassword }
        $problem = Get-AccountsPasswordProblem $name $password $policy
        if ($problem) {
            $source = if ($supplied) { '帶入的密碼' } else { '公開的預設密碼' }
            Stop-Provision 1 "帳號 ${name}：${source}不符合這台機器的密碼規則（$problem）"
        }
    }

    $shell = Get-ProvisionRegistryValue 'HKLM\SOFTWARE\OpenSSH' 'DefaultShell'
    if ($shell.exists -and [string]$shell.data -notmatch '(?:\A|[\\/])cmd(?:\.exe)?"?\s*\z') {
        Write-ProvisionWarning 'OpenSSH 的 DefaultShell 不是 cmd.exe，以 SSH 登入時不會出現預設密碼的提醒'
    }
    $script:AccountsPasswords = $passwords
    $script:AccountsList = $list
}

# ---- 密碼狀態（data-model.md「密碼狀態」） ----

# 密碼的變更時間（UTC 的 ticks）；沒有時間時是 0
function Get-AccountsPasswordTime {
    param([string]$Sid)
    $user = Get-LocalUser -SID $Sid -ErrorAction Stop
    if ($null -eq $user.PasswordLastSet) { return '0' }
    return [string]([DateTime]$user.PasswordLastSet).ToUniversalTime().Ticks
}

# 機器層級的紀錄；不存在或不完整時是 $null
function Get-AccountsRecord {
    param([string]$Sid)
    $path = "$script:AccountsPasswordKey\$Sid"
    $checked = Get-ProvisionRegistryValue $path 'Checked'
    $flag = Get-ProvisionRegistryValue $path 'IsDefault'
    if ($checked.kind -ne 'String' -or $flag.kind -ne 'DWord') { return $null }
    return [pscustomobject]@{ Checked = [string]$checked.data; IsDefault = $flag.data -eq '1' }
}

# 只允許 SYSTEM 與 Administrators；Reader 另外可以讀取（ExecuteKey 的權限就是讀取）
function Set-AccountsKeySecurity {
    param([string]$Path, [string]$Reader = '')
    (Open-ProvisionKey $Path -Create).Dispose()
    $security = [Security.AccessControl.RegistrySecurity]::new()
    $security.SetAccessRuleProtection($true, $false)
    foreach ($trusted in $ProvisionTrustedSids) {
        $security.AddAccessRule([Security.AccessControl.RegistryAccessRule]::new(
                [Security.Principal.SecurityIdentifier]$trusted, 'FullControl', 'ContainerInherit', 'None', 'Allow'))
    }
    if ($Reader) {
        $security.AddAccessRule([Security.AccessControl.RegistryAccessRule]::new(
                [Security.Principal.SecurityIdentifier]$Reader, 'ExecuteKey', 'None', 'None', 'Allow'))
    }
    $key = Open-ProvisionKey $Path -FullControl
    try {
        $key.SetAccessControl($security)
    } finally {
        $key.Dispose()
    }
}

function Set-AccountsRecord {
    param([string]$Sid, [string]$Time, [bool]$IsDefault)
    $path = "$script:AccountsPasswordKey\$Sid"
    Set-AccountsKeySecurity $script:AccountsPasswordKey
    Set-AccountsKeySecurity $path $Sid
    # 先寫結果再寫時間：時間相符時，結果一定是這個密碼的
    Set-ProvisionRegistryValue $path 'IsDefault' 'DWord' ([int]$IsDefault)
    Set-ProvisionRegistryValue $path 'Checked' 'String' $Time
}

# 使用者層級的紀錄；使用者沒有登入時讀不到，是 $null
function Get-AccountsUserRecord {
    param([string]$Sid)
    $key = [Microsoft.Win32.Registry]::Users.OpenSubKey("$Sid\Software\provision")
    if ($null -eq $key) { return $null }
    try {
        $checked = $key.GetValue('PasswordChecked')
        $flag = $key.GetValue('PasswordIsDefault')
    } finally {
        $key.Dispose()
    }
    if ($checked -isnot [string] -or $flag -isnot [int]) { return $null }
    return [pscustomobject]@{ Checked = $checked; IsDefault = $flag -eq 1 }
}

# 讀不到時是 -1
function Get-AccountsLockoutThreshold {
    try {
        Initialize-AccountsNative
        return [Provision.Accounts]::GetLockoutThreshold()
    } catch {
        return -1
    }
}

# 以公開的預設值登入一次：1 是相同，0 是不同，-1 是無法確認
function Test-AccountsDefaultPassword {
    param([string]$Name)
    Initialize-AccountsNative
    return [Provision.Accounts]::CheckPassword($Name, $script:AccountsDefaultPassword)
}

# 目前的密碼是否為公開的預設值；依序判斷，第一個成立的就是結果。
# 結果寫回機器層級的紀錄，同一個密碼不會再驗證一次，否則可能累積成帳號鎖定
function Resolve-AccountsPassword {
    param([string]$Sid, [string]$Name)
    $time = Get-AccountsPasswordTime $Sid
    $record = Get-AccountsRecord $Sid
    if ($null -ne $record -and $record.Checked -ceq $time) { return $record.IsDefault }

    $own = Get-AccountsUserRecord $Sid
    if ($null -ne $own -and $own.Checked -ceq $time) {
        Set-AccountsRecord $Sid $time $own.IsDefault
        return $own.IsDefault
    }

    $threshold = Get-AccountsLockoutThreshold
    $result = -1
    if ($threshold -eq 0 -or $threshold -ge 5) { $result = Test-AccountsDefaultPassword $Name }
    if ($result -lt 0) {
        # 沒有驗證。空的時間不會與任何密碼相符，但小程式要有紀錄才知道這個帳號在清單中
        if ($null -eq $record) { Set-AccountsRecord $Sid '' $false }
        return $false
    }
    Set-AccountsRecord $Sid $time ($result -eq 1)
    return $result -eq 1
}

# ---- 建立與修改帳號 ----

# Installed 中的帳號 SID
function Get-AccountsCreated {
    Get-ProvisionInstalled | Where-Object { $_ -match '\Aaccount:(.+)\z' } | ForEach-Object { $_.Substring(8) }
}

# Installed 中替既有帳號加入的群組：User 與 Group 都是 SID
function Get-AccountsJoined {
    foreach ($line in @(Get-ProvisionInstalled)) {
        if ($line -match '\Amember:([^:]+):([^:]+)\z') { [pscustomobject]@{ User = $Matches[1]; Group = $Matches[2] } }
    }
}

function ConvertTo-AccountsSecret {
    param([string]$Password)
    return [Net.NetworkCredential]::new('', $Password).SecurePassword
}

# 建立之後的任何一步失敗時，刪除這個剛建立的帳號
function New-AccountsUser {
    param([object]$Account, [string]$Password)
    $name = $Account.Name
    $sid = ''
    try {
        $user = New-LocalUser -Name $name -Password (ConvertTo-AccountsSecret $Password) -PasswordNeverExpires -ErrorAction Stop
        $sid = $user.SID.Value
        Set-ProvisionInstalled (@(Get-ProvisionInstalled) + "account:$sid")
        foreach ($group in $Account.Groups) { Add-LocalGroupMember -SID $group -Member $sid -ErrorAction Stop }
        Set-AccountsRecord $sid (Get-AccountsPasswordTime $sid) ($Password -ceq $script:AccountsDefaultPassword)
    } catch {
        $reason = Get-ProvisionErrorText $_.Exception
        try {
            Undo-AccountsUser $name $sid
        } catch {
            Stop-Provision 1 "無法建立帳號 ${name}：${reason}；也無法刪除這個未完成的帳號：$(Get-ProvisionErrorText $_.Exception)"
        }
        Stop-Provision 1 "無法建立帳號 ${name}：${reason}；沒有留下這個帳號"
    }
}

function Undo-AccountsUser {
    param([string]$Name, [string]$Sid)
    # 呼叫前已確認原本沒有這個帳號
    foreach ($user in @(Find-AccountsUser $Name)) { Remove-LocalUser -SID $user.SID -ErrorAction Stop }
    if (-not $Sid) { return }
    Set-ProvisionInstalled @(Get-ProvisionInstalled | Where-Object { $_ -ne "account:$Sid" })
    Remove-ProvisionKeyTree "$script:AccountsPasswordKey\$Sid"
}

# 既有的帳號：補上群組，帶入密碼時才重設
function Update-AccountsUser {
    param([object]$Account, [string]$Sid)
    foreach ($group in $Account.Groups) {
        if (@(Get-AccountsGroupMember $group) -contains $Sid) { continue }
        Add-LocalGroupMember -SID $group -Member $Sid -ErrorAction Stop
        # 由本專案建立的帳號會整個刪除，不必記下群組
        if (@(Get-AccountsCreated) -notcontains $Sid) {
            Set-ProvisionInstalled (@(Get-ProvisionInstalled) + "member:${Sid}:$group")
        }
    }
    if ($script:AccountsPasswords.ContainsKey($Account.Name)) {
        $password = $script:AccountsPasswords[$Account.Name]
        Set-LocalUser -SID $Sid -Password (ConvertTo-AccountsSecret $password) -ErrorAction Stop
        Set-AccountsRecord $Sid (Get-AccountsPasswordTime $Sid) ($password -ceq $script:AccountsDefaultPassword)
    } elseif ($null -eq (Get-AccountsRecord $Sid)) {
        $null = Resolve-AccountsPassword $Sid $Account.Name
    }
}

function Set-AccountsUser {
    param([object]$Account)
    $name = $Account.Name
    $users = @(Find-AccountsUser $name)
    if ($users.Count -gt 0) {
        Update-AccountsUser $Account $users[0].SID.Value
    } else {
        $supplied = $script:AccountsPasswords.ContainsKey($name)
        New-AccountsUser $Account $(if ($supplied) { $script:AccountsPasswords[$name] } else { $script:AccountsDefaultPassword })
    }
    $script:AccountsPasswordDone[$name] = $true
}

# 每個未達成處輸出一個字串
function Get-AccountsUserUnmet {
    param([object]$Account)
    $name = $Account.Name
    if ($script:AccountsPasswords.ContainsKey($name) -and -not $script:AccountsPasswordDone.ContainsKey($name)) {
        "帳號 $name 帶入的密碼尚未設定"
    }
    $users = @(Find-AccountsUser $name)
    if ($users.Count -eq 0) {
        "帳號 $name 不存在"
        return
    }
    $sid = $users[0].SID.Value
    if (-not $users[0].Enabled) { "帳號 $name 已停用" }
    foreach ($group in $Account.Groups) {
        if (@(Get-AccountsGroupMember $group) -notcontains $sid) { "帳號 $name 不在群組 $group" }
    }
    # 只看有沒有紀錄：時間不同表示使用者改過密碼，由結尾與登入時的提醒重新判斷
    if ($null -eq (Get-AccountsRecord $sid)) { "帳號 $name 的密碼狀態還沒有檢查" }
}

# ---- 登入時的提醒 ----

# 檔名對應到內容的位元組
function Get-AccountsProgram {
    $source = $script:AccountsReminderSource.Replace('@NATIVE@', $script:AccountsNative)
    $source = $source.Replace('@PASSWORD@', $script:AccountsDefaultPassword)
    $source = $source.Replace('@KEY@', $script:AccountsPasswordKey.Substring($script:AccountsPasswordKey.IndexOf('\') + 1))
    # cmd.exe 會把 BOM 當成命令的一部分，所以只有 .ps1 使用
    return @{
        'password-reminder.ps1' = [byte[]]([byte[]](0xEF, 0xBB, 0xBF) + $ProvisionUtf8.GetBytes($source + "`n"))
        'password-reminder.cmd' = [Text.Encoding]::ASCII.GetBytes($script:AccountsReminderCommand)
    }
}

# 輸出內容不符或不存在的檔名
function Get-AccountsProgramUnmet {
    $programs = Get-AccountsProgram
    foreach ($name in @($programs.Keys)) {
        $path = Join-Path $script:AccountsDirectory $name
        if (-not [IO.File]::Exists($path) -or (Get-ProvisionFileHash $path) -cne (Get-ProvisionBytesHash $programs[$name])) { $name }
    }
}

# 權限由 Program Files 繼承：一般使用者只能讀取與執行
function Set-AccountsProgram {
    $programs = Get-AccountsProgram
    [void][IO.Directory]::CreateDirectory($script:AccountsDirectory)
    foreach ($name in @(Get-AccountsProgramUnmet)) {
        [IO.File]::WriteAllBytes((Join-Path $script:AccountsDirectory $name), [byte[]]$programs[$name])
    }
}

function Remove-AccountsProgram {
    if (-not [IO.Directory]::Exists($script:AccountsDirectory)) { return }
    foreach ($name in 'password-reminder.ps1', 'password-reminder.cmd') {
        [IO.File]::Delete((Join-Path $script:AccountsDirectory $name))
    }
    if (@([IO.Directory]::GetFileSystemEntries($script:AccountsDirectory)).Count -eq 0) {
        [IO.Directory]::Delete($script:AccountsDirectory)
    }
}

# 多人同時登入時各執行一次，所以 MultipleInstancesPolicy 必須是 Parallel
function New-AccountsTaskText {
    $execute = [Security.SecurityElement]::Escape((Get-ProvisionPowerShell))
    $program = Join-Path $script:AccountsDirectory 'password-reminder.ps1'
    $arguments = [Security.SecurityElement]::Escape(
        "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$program`"")
    return @"
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>provision: remind users who still use the public default password</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
    </LogonTrigger>
    <SessionStateChangeTrigger>
      <Enabled>true</Enabled>
      <StateChange>RemoteConnect</StateChange>
    </SessionStateChangeTrigger>
    <SessionStateChangeTrigger>
      <Enabled>true</Enabled>
      <StateChange>ConsoleConnect</StateChange>
    </SessionStateChangeTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <GroupId>S-1-5-32-545</GroupId>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>Parallel</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <Enabled>true</Enabled>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$execute</Command>
      <Arguments>$arguments</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

# Path 例如 Principals/Principal/GroupId；元素不存在時是 Default
function Get-AccountsXmlText {
    param([Xml.XmlNode]$Node, [string]$Path, [string]$Default = '')
    $query = @($Path.Split('/') | ForEach-Object { "*[local-name()='$_']" }) -join '/'
    $found = $Node.SelectSingleNode($query)
    if ($null -eq $found) { return $Default }
    return $found.InnerText.Trim()
}

# 影響提醒的欄位；匯出的 XML 可能省略預設值或多出其他欄位，所以不直接比對文字
function Get-AccountsTaskSummary {
    param([string]$Text)
    $task = ([xml]$Text).DocumentElement
    $group = Get-AccountsXmlText $task 'Principals/Principal/GroupId'
    if ($group -and $group -notmatch '\AS-1-') {
        try {
            $group = ([Security.Principal.NTAccount]$group).Translate([Security.Principal.SecurityIdentifier]).Value
        } catch {
            $group = 'unknown'
        }
    }
    $triggers = @($task.SelectNodes("*[local-name()='Triggers']/*") | ForEach-Object {
            $trigger = $_
            @(
                $trigger.LocalName
                Get-AccountsXmlText $trigger 'Enabled' 'true'
                foreach ($field in 'StateChange', 'UserId', 'Delay', 'EndBoundary') { Get-AccountsXmlText $trigger $field }
            ) -join '|'
        } | Sort-Object)
    $lines = @(
        $group
        Get-AccountsXmlText $task 'Principals/Principal/RunLevel' 'LeastPrivilege'
        Get-AccountsXmlText $task 'Settings/MultipleInstancesPolicy' 'IgnoreNew'
        Get-AccountsXmlText $task 'Settings/DisallowStartIfOnBatteries' 'true'
        Get-AccountsXmlText $task 'Settings/StopIfGoingOnBatteries' 'true'
        Get-AccountsXmlText $task 'Settings/RunOnlyIfIdle' 'false'
        Get-AccountsXmlText $task 'Settings/RunOnlyIfNetworkAvailable' 'false'
        Get-AccountsXmlText $task 'Settings/Enabled' 'true'
        Get-AccountsXmlText $task 'Settings/ExecutionTimeLimit' 'PT72H'
        [string]$task.SelectNodes("*[local-name()='Actions']/*").Count
        Get-AccountsXmlText $task 'Actions/Exec/Command'
        Get-AccountsXmlText $task 'Actions/Exec/Arguments'
    )
    return ($lines + $triggers) -join "`n"
}

function Get-AccountsScheduledTask {
    Get-ScheduledTask -TaskPath '\' -TaskName $script:AccountsTask -ErrorAction SilentlyContinue
}

function Test-AccountsTask {
    if ($null -eq (Get-AccountsScheduledTask)) { return $false }
    $now = [string](Export-ScheduledTask -TaskPath '\' -TaskName $script:AccountsTask -ErrorAction Stop)
    return (Get-AccountsTaskSummary $now) -eq (Get-AccountsTaskSummary (New-AccountsTaskText))
}

# cmd.exe 啟動時執行的內容。只有 SSH 的互動登入有 SSH_TTY；PROVISION_REMINDED 讓之後再啟動的 cmd.exe 不重複提醒
function Get-AccountsAutoRunPrefix {
    $program = Join-Path $script:AccountsDirectory 'password-reminder.cmd'
    return "(if defined SSH_TTY if not defined PROVISION_REMINDED (set `"PROVISION_REMINDED=1`"& call `"$program`"))"
}

# 把提醒放在原有的內容之前；括號之後以 & 接上，所以原有的內容一定會執行
function Join-AccountsAutoRun {
    param([string]$Current)
    # 先去掉已經加入的部分，例如路徑不同的舊內容
    $pattern = '\A\(if defined SSH_TTY if not defined PROVISION_REMINDED \(.*?password-reminder\.cmd"\)\)(?:& )?'
    $rest = [regex]::Replace($Current, $pattern, '')
    $prefix = Get-AccountsAutoRunPrefix
    if ($rest.Trim() -eq '') { return $prefix }
    return "$prefix& $rest"
}

# 不是文字的值 cmd.exe 不會執行，視為沒有內容
function Get-AccountsAutoRun {
    $value = Get-ProvisionRegistryValue $script:AccountsCommandKey 'AutoRun'
    $isText = @('String', 'ExpandString') -contains $value.kind
    return [pscustomobject]@{
        Exists = $isText
        Kind   = $(if ($isText) { $value.kind } else { 'String' })
        Text   = $(if ($isText) { [string]$value.data } else { '' })
    }
}

function Test-AccountsAutoRun {
    $now = Get-AccountsAutoRun
    return $now.Exists -and $now.Text -ceq (Join-AccountsAutoRun $now.Text)
}

function Set-AccountsAutoRun {
    $now = Get-AccountsAutoRun
    Set-ProvisionRegistryValue $script:AccountsCommandKey 'AutoRun' $now.Kind (Join-AccountsAutoRun $now.Text)
}

function Get-AccountsReminderUnmet {
    foreach ($name in @(Get-AccountsProgramUnmet)) { "$name 不存在或內容不符" }
    if (-not (Test-AccountsTask)) { "排程工作 $script:AccountsTask 不存在或內容不符" }
    if (-not (Test-AccountsAutoRun)) { 'AutoRun 沒有預設密碼的提醒' }
}

function Enable-AccountsReminder {
    Set-AccountsProgram
    if (-not (Test-AccountsTask)) {
        $null = Register-ScheduledTask -TaskPath '\' -TaskName $script:AccountsTask -Xml (New-AccountsTaskText) -Force -ErrorAction Stop
    }
    if (-not (Test-AccountsAutoRun)) { Set-AccountsAutoRun }
}

# ---- 執行結尾的提醒 ----

# 有紀錄且仍使用公開預設值的帳號，每個一行
function Get-AccountsNotice {
    $root = Open-ProvisionKey $script:AccountsPasswordKey
    if ($null -eq $root) { return }
    try {
        $sids = @($root.GetSubKeyNames())
    } finally {
        $root.Dispose()
    }
    foreach ($user in @(Get-AccountsUser | Sort-Object -Property Name)) {
        if ($sids -notcontains $user.SID.Value) { continue }
        $isDefault = $false
        try {
            $isDefault = Resolve-AccountsPassword $user.SID.Value $user.Name
        } catch {
            Write-ProvisionWarning "無法確認帳號 $($user.Name) 是否使用公開的預設密碼：$(Get-ProvisionErrorText $_.Exception)"
        }
        if ($isDefault) { "提醒：帳號 $($user.Name) 使用公開的預設密碼，請立即更改" }
    }
}

function Write-AccountsNoticeLine {
    param([string[]]$Lines)
    if ($env:PROVISION_NOTICE_FILE) {
        [IO.File]::AppendAllText($env:PROVISION_NOTICE_FILE, ($Lines -join "`n") + "`n", $ProvisionUtf8)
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
    foreach ($line in $Lines) { Write-ProvisionLine $line }
    if ($null -ne $encoding) {
        try { [Console]::OutputEncoding = $encoding } catch { $encoding = $null }
    }
}

# 在流程結束後執行，成功、略過與失敗都一樣；不改變結束碼。已交給該版執行時由它提醒
function Write-AccountsNotice {
    if ($script:Action -ne 'apply' -or $script:ProvisionContext.Delegated) { return }
    # 流程的暫存目錄已經刪除，需要時重新建立
    $script:ProvisionContext.Temp = ''
    try {
        if (-not (Test-ProvisionAdministrator)) { return }
        $lines = @(Get-AccountsNotice)
        if ($lines.Count -gt 0) { Write-AccountsNoticeLine $lines }
    } catch {
        Write-ProvisionWarning "無法確認是否使用公開的預設密碼：$(Get-ProvisionErrorText $_.Exception)"
    } finally {
        $temp = $script:ProvisionContext.Temp
        if ($temp -and [IO.Directory]::Exists($temp)) {
            try { [IO.Directory]::Delete($temp, $true) } catch { Write-ProvisionWarning "無法刪除暫存目錄 $temp" }
        }
    }
}

# ---- 還原 ----

# 登入中、中斷連線的工作階段與 SSH 都會載入使用者設定檔
function Test-AccountsProfileLoaded {
    param([string]$Sid)
    $key = [Microsoft.Win32.Registry]::Users.OpenSubKey($Sid)
    if ($null -ne $key) {
        $key.Dispose()
        return $true
    }
    $profiles = @(Get-CimInstance -ClassName Win32_UserProfile -Filter "SID='$Sid'" -ErrorAction Stop)
    return @($profiles | Where-Object { $_.Loaded }).Count -gt 0
}

# 在任何改動之前判斷。只有會移除 Administrators 的成員時，才需要確認還有其他可用的管理帳號
function Assert-AccountsRestorable {
    $users = @(Get-AccountsUser)
    $created = @(Get-AccountsCreated)
    $current = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    foreach ($user in @($users | Where-Object { $created -contains $_.SID.Value })) {
        $sid = $user.SID.Value
        if ($sid -eq $current) { Stop-Provision 1 "會刪除目前執行的帳號 $($user.Name)；請改用其他管理帳號還原，沒有刪除任何帳號" }
        if (Test-AccountsProfileLoaded $sid) {
            Stop-Provision 1 "帳號 $($user.Name) 仍在登入中（包含中斷連線的工作階段與 SSH）；請先登出再還原，沒有刪除任何帳號"
        }
    }
    $removed = $created + @(Get-AccountsJoined | Where-Object { $_.Group -eq $script:AccountsAdminGroup } | ForEach-Object { $_.User })
    $admins = @(Get-AccountsGroupMember $script:AccountsAdminGroup)
    if (@($admins | Where-Object { $removed -contains $_ }).Count -eq 0) { return }
    $usable = @($users | Where-Object {
            $admins -contains $_.SID.Value -and $removed -notcontains $_.SID.Value -and $_.Enabled -and
            ($null -eq $_.AccountExpires -or $_.AccountExpires -gt [DateTime]::Now)
        })
    if ($usable.Count -eq 0) {
        Stop-Provision 1 '還原後沒有剩下可用的本機管理帳號；請先啟用或建立另一個管理帳號，沒有刪除任何帳號'
    }
}

# 只刪除帳號，保留使用者設定檔的目錄並印出位置
function Remove-AccountsUser {
    param([object]$User)
    $profilePath = Get-ProvisionRegistryValue "$script:AccountsProfileKey\$($User.SID.Value)" 'ProfileImagePath'
    Remove-LocalUser -SID $User.SID -ErrorAction Stop
    if (-not $profilePath.exists) { return }
    $directory = [Environment]::ExpandEnvironmentVariables([string]$profilePath.data)
    if ([IO.Directory]::Exists($directory)) { Write-ProvisionLine "已刪除帳號 $($User.Name)，保留它的檔案：$directory" }
}

# 可重複執行：已不存在的帳號、群組與成員都略過
function Restore-AccountsUser {
    foreach ($joined in @(Get-AccountsJoined)) {
        if (@(Get-AccountsGroupMember $joined.Group) -contains $joined.User) {
            Remove-LocalGroupMember -SID $joined.Group -Member $joined.User -ErrorAction Stop
        }
    }
    $created = @(Get-AccountsCreated)
    foreach ($user in @(Get-AccountsUser | Where-Object { $created -contains $_.SID.Value })) { Remove-AccountsUser $user }
}

function Disable-AccountsReminder {
    param([object]$AutoRun)
    if ($null -ne (Get-AccountsScheduledTask)) {
        Unregister-ScheduledTask -TaskPath '\' -TaskName $script:AccountsTask -Confirm:$false -ErrorAction Stop
    }
    Restore-ProvisionRegistryValue $AutoRun
    Remove-AccountsProgram
    Remove-ProvisionKeyTree $script:AccountsPasswordKey
}

function Restore-AccountsRemoteDesktop {
    param([object]$Original)
    $wasOpen = Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal)
    Restore-ProvisionRemoteDesktop 'accounts' $Original
    if ($wasOpen -and -not (Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal))) {
        Write-ProvisionLine '遠端桌面已設回套用前的關閉狀態；termwrap 或 rds-host 還沒有還原時，也不能以遠端桌面連線'
    }
}

# 每個不符處輸出一個字串
function Get-AccountsRestoreUnmet {
    param([object]$Original)
    $created = @(Get-AccountsCreated)
    foreach ($user in @(Get-AccountsUser | Where-Object { $created -contains $_.SID.Value })) { "帳號 $($user.Name) 還沒有刪除" }
    foreach ($joined in @(Get-AccountsJoined)) {
        if (@(Get-AccountsGroupMember $joined.Group) -contains $joined.User) { "群組 $($joined.Group) 還有套用時加入的帳號" }
    }
    if ($null -ne (Get-AccountsScheduledTask)) { "排程工作 $script:AccountsTask 還沒有刪除" }
    foreach ($name in 'password-reminder.ps1', 'password-reminder.cmd') {
        if ([IO.File]::Exists((Join-Path $script:AccountsDirectory $name))) { "$name 還沒有刪除" }
    }
    if (-not (Test-ProvisionRegistryValue $Original.autoRun)) { 'AutoRun 與原值不同' }
    if ($null -eq (Get-ProvisionMissingKey $script:AccountsPasswordKey)) { '密碼狀態的紀錄還沒有刪除' }
    Get-ProvisionRemoteDesktopRestoreUnmet 'accounts' $Original.remoteDesktop
}

# ---- 執行 ----

# Invoke-ProvisionItem 會結束腳本，但 finally 仍會執行，所以提醒一定在結果與錯誤之後（research.md R4）
try {
    Invoke-ProvisionItem -Name 'accounts' -Action $Action -Version $Version `
        -ReadOriginal {
            [ordered]@{
                remoteDesktop = Get-ProvisionRemoteDesktopOriginal
                autoRun       = Get-ProvisionRegistryValue $script:AccountsCommandKey 'AutoRun'
            }
        } `
        -TestApplied {
            # 已達成時不會執行 Prepare，所以輸入在這裡檢查；這時還沒有建立狀態
            Initialize-AccountsInput
            foreach ($account in $script:AccountsList) { Get-AccountsUserUnmet $account }
            Get-AccountsReminderUnmet
            Get-ProvisionRemoteDesktopUnmet 'accounts'
        } `
        -Apply {
            param($original, $prepared)
            # 先準備提醒：使用公開預設密碼的帳號一出現就會提醒
            Enable-AccountsReminder
            foreach ($account in $script:AccountsList) { Set-AccountsUser $account }
            Enable-ProvisionRemoteDesktop 'accounts'
        } `
        -Restore {
            param($original, $isDefault)
            Assert-AccountsRestorable
            Restore-AccountsUser
            Disable-AccountsReminder $original.autoRun
            Restore-AccountsRemoteDesktop $original.remoteDesktop
        } `
        -TestRestored {
            param($original, $isDefault)
            Get-AccountsRestoreUnmet $original
        } `
        -GetDefault {
            param($platform)
            if ($script:AccountsPlatforms -contains $platform) {
                @{
                    remoteDesktop = New-ProvisionRegistrySnapshot $script:ProvisionTerminalServerKey 'fDenyTSConnections' 'DWord' '1'
                    autoRun       = New-ProvisionRegistrySnapshot $script:AccountsCommandKey 'AutoRun'
                }
            }
        }
} finally {
    Write-AccountsNotice
}
