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

# 工作階段的動作才需要；編譯器只支援 C# 5。結構是 public，否則沒有指定值的欄位會產生警告，Add-Type 視為錯誤
function Add-SessionType {
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

public sealed class ProvisionSession
{
    public int Id;
    public string User;
    public bool Active;
    public bool Remote;
    public long LogonTime;
}

public static class ProvisionWts
{
    [StructLayout(LayoutKind.Sequential)]
    public struct SessionEntry
    {
        public int SessionId;
        public IntPtr WinStationName;
        public int State;
    }

    // WTSINFOW
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct SessionDetail
    {
        public int State;
        public int SessionId;
        public int IncomingBytes;
        public int OutgoingBytes;
        public int IncomingFrames;
        public int OutgoingFrames;
        public int IncomingCompressedBytes;
        public int OutgoingCompressedBytes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string WinStationName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 17)] public string Domain;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 21)] public string UserName;
        public long ConnectTime;
        public long DisconnectTime;
        public long LastInputTime;
        public long LogonTime;
        public long CurrentTime;
    }

    private const int StateActive = 0;
    private const int StateListen = 6;
    private const int InfoUserName = 5;
    private const int InfoClientProtocolType = 16;
    private const int InfoSessionInfo = 24;
    private const int ProtocolRdp = 2;

    [DllImport("wtsapi32.dll", EntryPoint = "WTSEnumerateSessionsW", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool WTSEnumerateSessions(IntPtr server, int reserved, int version, out IntPtr list, out int count);

    [DllImport("wtsapi32.dll", EntryPoint = "WTSQuerySessionInformationW", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool WTSQuerySessionInformation(IntPtr server, int id, int kind, out IntPtr buffer, out int size);

    [DllImport("wtsapi32.dll", SetLastError = true)]
    private static extern bool WTSLogoffSession(IntPtr server, int id, bool wait);

    [DllImport("wtsapi32.dll")]
    private static extern void WTSFreeMemory(IntPtr memory);

    [DllImport("kernel32.dll")]
    private static extern int WTSGetActiveConsoleSessionId();

    // 列舉之後工作階段可能已結束：找不到檔案、正在關閉、找不到工作階段
    private static bool IsGone(int error)
    {
        return error == 2 || error == 7007 || error == 7022;
    }

    // 取不到時是 IntPtr.Zero；有內容時由呼叫端釋放
    private static IntPtr Query(int id, int kind, bool required)
    {
        IntPtr buffer;
        int size;
        if (WTSQuerySessionInformation(IntPtr.Zero, id, kind, out buffer, out size)) { return buffer; }
        int error = Marshal.GetLastWin32Error();
        if (required && !IsGone(error)) { throw new Win32Exception(error); }
        return IntPtr.Zero;
    }

    private static string GetUser(int id)
    {
        IntPtr buffer = Query(id, InfoUserName, true);
        if (buffer == IntPtr.Zero) { return ""; }
        try { return Marshal.PtrToStringUni(buffer); }
        finally { WTSFreeMemory(buffer); }
    }

    private static int GetProtocol(int id)
    {
        IntPtr buffer = Query(id, InfoClientProtocolType, false);
        if (buffer == IntPtr.Zero) { return 0; }
        try { return Marshal.ReadInt16(buffer); }
        finally { WTSFreeMemory(buffer); }
    }

    private static long GetLogonTime(int id)
    {
        IntPtr buffer = Query(id, InfoSessionInfo, true);
        if (buffer == IntPtr.Zero) { return 0; }
        try { return ((SessionDetail)Marshal.PtrToStructure(buffer, typeof(SessionDetail))).LogonTime; }
        finally { WTSFreeMemory(buffer); }
    }

    // 沒有作用中的主控台工作階段時是 -1
    public static int GetConsoleId()
    {
        return WTSGetActiveConsoleSessionId();
    }

    // 接聽用的除外；沒有登入的使用者時 User 是空字串
    public static ProvisionSession[] GetSessions()
    {
        int console = WTSGetActiveConsoleSessionId();
        IntPtr list;
        int count;
        if (!WTSEnumerateSessions(IntPtr.Zero, 0, 1, out list, out count))
        {
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        List<ProvisionSession> sessions = new List<ProvisionSession>();
        try
        {
            int size = Marshal.SizeOf(typeof(SessionEntry));
            for (int i = 0; i < count; i++)
            {
                IntPtr item = new IntPtr(list.ToInt64() + (long)i * size);
                SessionEntry entry = (SessionEntry)Marshal.PtrToStructure(item, typeof(SessionEntry));
                if (entry.State == StateListen) { continue; }
                ProvisionSession session = new ProvisionSession();
                session.Id = entry.SessionId;
                session.Active = entry.State == StateActive;
                session.User = GetUser(entry.SessionId);
                if (session.User.Length > 0)
                {
                    // 中斷的 RDP 工作階段，協定可能變成 0 或取不到，所以不在主控台上的也算遠端。
                    // 切換使用者後留在背景的本機工作階段無法區分，也會算進來；工具在連線前已登出本機桌面
                    string name = Marshal.PtrToStringUni(entry.WinStationName);
                    session.Remote = GetProtocol(entry.SessionId) == ProtocolRdp ||
                        (entry.SessionId != console && !string.Equals(name, "Console", StringComparison.OrdinalIgnoreCase));
                    session.LogonTime = GetLogonTime(entry.SessionId);
                }
                sessions.Add(session);
            }
        }
        finally
        {
            WTSFreeMemory(list);
        }
        return sessions.ToArray();
    }

    // 只送出要求，不等待
    public static void Logoff(int id)
    {
        if (WTSLogoffSession(IntPtr.Zero, id, false)) { return; }
        int error = Marshal.GetLastWin32Error();
        if (!IsGone(error)) { throw new Win32Exception(error); }
    }
}
'@
}

# 一行 JSON 陣列；logon_ticks 是登入時間的 FILETIME，以字串表示
function Get-RemoteSession {
    $sessions = @(foreach ($session in [ProvisionWts]::GetSessions()) {
            if ($session.Remote) {
                @{ id = $session.Id; user = $session.User; active = $session.Active; logon_ticks = [string]$session.LogonTime }
            }
        })
    # 以 -InputObject 傳入，單一元素才不會被展開
    ConvertTo-Json -Compress -InputObject $sessions
}

function Invoke-RemoteLogoff {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $requested = @()
    while ($true) {
        $sessions = @([ProvisionWts]::GetSessions())
        foreach ($session in $sessions) {
            if ($session.Remote -and $requested -notcontains $session.Id) {
                [ProvisionWts]::Logoff($session.Id)
                $requested += $session.Id
            }
        }
        # 使用者名稱可能先消失，所以等到工作階段本身不存在
        if (@($sessions | Where-Object { $requested -contains $_.Id }).Count -eq 0) { return }
        if ($watch.Elapsed.TotalSeconds -ge 120) { throw '遠端工作階段沒有在 120 秒內登出' }
        Start-Sleep -Milliseconds 500
    }
}

# 只看原本的工作階段。登出後一般不會再自動登入，除非設定了 ForceAutoLogon；這裡不改動受測系統的設定
function Invoke-ConsoleLogoff {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $id = [ProvisionWts]::GetConsoleId()
    $requested = $false
    while (@([ProvisionWts]::GetSessions() | Where-Object { $_.Id -eq $id -and $_.User }).Count -gt 0) {
        if (-not $requested) {
            [ProvisionWts]::Logoff($id)
            $requested = $true
        }
        if ($watch.Elapsed.TotalSeconds -ge 120) { throw '本機桌面沒有在 120 秒內登出' }
        Start-Sleep -Milliseconds 500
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
} elseif ($Action -ceq 'sessions') {
    Add-SessionType
    Get-RemoteSession
} elseif ($Action -ceq 'logoff-remote') {
    Add-SessionType
    Invoke-RemoteLogoff
} elseif ($Action -ceq 'logoff-console') {
    Add-SessionType
    Invoke-ConsoleLogoff
} else {
    throw '不認得的動作'
}
exit 0
