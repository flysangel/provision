# provision 的遠端桌面共用函式。原稿是 windows/lib/remote-desktop.ps1，由 tools embed 寫入 accounts、termwrap、rds-host 與
# remote-desktop-status 的共用區段之後；不要在各腳本內修改。只定義函式與常數，載入時不輸出、不改動系統。
# 使用共用區段的函式，所以也只能在 Invoke-ProvisionItem 的 scriptblock 或 Invoke-ProvisionMain 內呼叫。
#
# == 開啟遠端桌面 ==（<項目> 是 accounts、termwrap 或 rds-host；<快照> 來自 Get-ProvisionRemoteDesktopOriginal）
# Get-ProvisionRemoteDesktopPort                      遠端桌面設定的 TCP 埠（整數）
# Test-ProvisionRemoteDesktopDenied                   群組原則禁止遠端桌面時為 $true
# Assert-ProvisionRemoteDesktopAllowed                群組原則禁止時以 1 停止；不改政策。在改動前呼叫，例如 Prepare
# Get-ProvisionRemoteDesktopOriginal                  fDenyTSConnections 的登錄快照，放入 ReadOriginal
# Enable-ProvisionRemoteDesktop <項目>                開啟遠端桌面、啟動服務，建立或修正規則 provision-rdp-<項目>；不改 NLA
# Get-ProvisionRemoteDesktopUnmet <項目>              每個未達成處輸出一個字串，達成時不輸出
# Restore-ProvisionRemoteDesktop <項目> <快照>        只刪除自己的規則；套用前是關閉的才設回，套用前就開啟的不改動
# Get-ProvisionRemoteDesktopRestoreUnmet <項目> <快照>  每個不符處輸出一個字串
#
# == 讀取狀態 ==（不改動系統；除了下面註明的情形，讀取失敗時丟出例外）
# Get-ProvisionTermWrapDirectory                      TermWrap 的目錄
# Test-ProvisionTermWrapConfigured                    ServiceDll 指向我們的 TermWrap.dll 時為 $true
# Test-ProvisionRemoteDesktopListening                本機正在接聽遠端桌面的埠時為 $true
# Get-ProvisionTermWrapState                          回傳物件：
#   Installed   布林；ServiceDll 指向我們的 TermWrap.dll，或目錄內有檔案
#   Configured  布林；ServiceDll 指向我們的 TermWrap.dll。已生效但不是 $true 時，服務重新啟動後會失效
#   Files       完整、遺失、內容不符、沒有安裝
#   BadFiles    造成「遺失」或「內容不符」的檔名陣列；兩者都有時 Files 是「遺失」，只列出遺失的
#   Active      是、否、無法確認；檢查生效時的任何失敗都是「無法確認」，MUST NOT 當成生效
#   Reason      Active 不是「是」時的原因
#   服務剛啟動時可能還沒有接聽，要等待的呼叫端自行重複讀取。
# Get-ProvisionWindowsFeature [名稱...]               只用於 Windows Server；Get-WindowsFeature 的結果，暫時失敗時重試
# Get-ProvisionSessionHostState                       只用於 Windows Server，回傳物件：
#   Role              是、否、等待重開機（安裝或移除都算）
#   LicensingMode     每裝置、每使用者、沒有設定
#   LicenseServers    字串陣列
#   MultipleSessions  允許、不允許
#   角色已生效時，前兩項授權設定是服務實際使用的值；還沒有生效時是政策機碼的值。

$ProvisionTerminalServerKey = 'HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server'
$ProvisionTerminalPolicyKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$ProvisionTermServiceKey = 'HKLM\SYSTEM\CurrentControlSet\Services\TermService'

# TermWrap 的固定值（data-model.md）；換版本時全部一起更新
$ProvisionTermWrapUrl = 'https://github.com/llccd/TermWrap/releases/download/v0.7/TermWrap-0.7.zip'
$ProvisionTermWrapSize = 482835
$ProvisionTermWrapSha256 = '096cc075e4d2ebbf2587f19d5e9a3003181e1d3ae44c514e0532ba222f82afc4'
# zip 內的 x64/<檔名>
$ProvisionTermWrapFiles = [ordered]@{
    'TermWrap.dll' = @{ Size = 16896; Sha256 = '0d213d44a0fe0e6d174d81d7d986c29d306466f460e429b1b946d994f562a2d4' }
    'Zydis.dll'    = @{ Size = 635904; Sha256 = 'afbdbaf38b8f2789731ab83700b1f4f0095056c3f073288cfe773a103ddbdf81' }
}
# v0.7 的 DefPolicyPatch 寫入的位元組（十六進位）；共三組，第一組有兩種暫存器。符合任一個即可
$ProvisionTermWrapPatches = @(
    'B8 00 01 00 00 89 81 38 06 00 00 90'
    'B8 00 01 00 00 89 87 38 06 00 00 90'
    'BF 00 01 00 00 89 B9 38 06 00 00 90 90 90'
    'C7 87 38 06 00 00 00 01 00 00 EB'
)

# 只讀取其他行程的記憶體。PowerShell 5.1 的編譯器只支援 C# 5
$ProvisionServiceMemorySource = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

public static class ProvisionServiceMemory
{
    public const int PatchMissing = 0;
    public const int PatchFound = 1;
    public const int ModuleMissing = 2;
    public const int ImageDiffers = 3;

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    private struct TokenPrivilege
    {
        public uint Count;
        public long Luid;
        public uint Attributes;
    }

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, uint processId);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool ReadProcessMemory(IntPtr process, IntPtr address, [Out] byte[] buffer, IntPtr size, out IntPtr read);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool LookupPrivilegeValue(string system, string name, out long luid);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool AdjustTokenPrivileges(IntPtr token, bool disableAll, ref TokenPrivilege state, uint length, IntPtr previous, IntPtr returned);

    [DllImport("psapi.dll", SetLastError = true)]
    private static extern bool EnumProcessModulesEx(IntPtr process, [Out] IntPtr[] modules, uint size, out uint needed, uint filter);

    [DllImport("psapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetModuleFileNameEx(IntPtr process, IntPtr module, StringBuilder name, uint size);

    private static void EnableDebugPrivilege()
    {
        IntPtr token;
        // TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY
        if (!OpenProcessToken(GetCurrentProcess(), 0x28, out token)) throw new Win32Exception();
        try
        {
            TokenPrivilege state = new TokenPrivilege();
            state.Count = 1;
            state.Attributes = 2;
            if (!LookupPrivilegeValue(null, "SeDebugPrivilege", out state.Luid)) throw new Win32Exception();
            bool done = AdjustTokenPrivileges(token, false, ref state, 0, IntPtr.Zero, IntPtr.Zero);
            // ERROR_NOT_ALL_ASSIGNED is reported even though the call succeeds
            int error = Marshal.GetLastWin32Error();
            if (!done || error != 0) throw new Win32Exception(error);
        }
        finally
        {
            CloseHandle(token);
        }
    }

    private static IntPtr Open(int processId)
    {
        EnableDebugPrivilege();
        // PROCESS_QUERY_INFORMATION | PROCESS_VM_READ
        IntPtr process = OpenProcess(0x410, false, (uint)processId);
        if (process == IntPtr.Zero) throw new Win32Exception();
        return process;
    }

    private static List<IntPtr> GetModules(IntPtr process)
    {
        IntPtr[] modules = new IntPtr[1024];
        while (true)
        {
            uint size = (uint)(modules.Length * IntPtr.Size);
            uint needed;
            // LIST_MODULES_64BIT
            if (!EnumProcessModulesEx(process, modules, size, out needed, 2)) throw new Win32Exception();
            int count = (int)(needed / (uint)IntPtr.Size);
            if (count <= modules.Length)
            {
                List<IntPtr> result = new List<IntPtr>();
                for (int i = 0; i < count; i++) result.Add(modules[i]);
                return result;
            }
            modules = new IntPtr[count + 64];
        }
    }

    private static string GetPath(IntPtr process, IntPtr module)
    {
        StringBuilder name = new StringBuilder(32768);
        if (GetModuleFileNameEx(process, module, name, (uint)name.Capacity) == 0) throw new Win32Exception();
        string path = name.ToString();
        return path.StartsWith(@"\\?\", StringComparison.Ordinal) ? path.Substring(4) : path;
    }

    private static byte[] Read(IntPtr process, long address, int length)
    {
        byte[] buffer = new byte[length];
        IntPtr read;
        if (!ReadProcessMemory(process, new IntPtr(address), buffer, new IntPtr(length), out read)) throw new Win32Exception();
        if (read.ToInt64() != length) throw new IOException("Incomplete memory read");
        return buffer;
    }

    private static byte[] ParseHex(string text)
    {
        string[] parts = text.Split(' ');
        byte[] bytes = new byte[parts.Length];
        for (int i = 0; i < parts.Length; i++) bytes[i] = Convert.ToByte(parts[i], 16);
        return bytes;
    }

    private static bool Matches(byte[] data, int offset, byte[] pattern)
    {
        if (offset + pattern.Length > data.Length) return false;
        for (int i = 0; i < pattern.Length; i++)
        {
            if (data[offset + i] != pattern[i]) return false;
        }
        return true;
    }

    public static string[] GetModulePaths(int processId)
    {
        IntPtr process = Open(processId);
        try
        {
            List<string> paths = new List<string>();
            foreach (IntPtr module in GetModules(process)) paths.Add(GetPath(process, module));
            return paths.ToArray();
        }
        finally
        {
            CloseHandle(process);
        }
    }

    // Looks for a pattern in the executable sections of the loaded module, at a place where the file on disk differs
    public static int FindPatch(int processId, string filePath, string[] patterns)
    {
        List<byte[]> wanted = new List<byte[]>();
        foreach (string pattern in patterns) wanted.Add(ParseHex(pattern));
        byte[] file = File.ReadAllBytes(filePath);
        IntPtr process = Open(processId);
        try
        {
            long module = 0;
            foreach (IntPtr candidate in GetModules(process))
            {
                string name = Path.GetFileName(GetPath(process, candidate));
                if (String.Equals(name, Path.GetFileName(filePath), StringComparison.OrdinalIgnoreCase))
                {
                    module = candidate.ToInt64();
                    break;
                }
            }
            if (module == 0) return ModuleMissing;

            int header = BitConverter.ToInt32(file, 0x3C);
            byte[] memoryHeader = Read(process, module, 4096);
            if (BitConverter.ToInt32(memoryHeader, 0x3C) != header) return ImageDiffers;
            // TimeDateStamp, SizeOfImage, CheckSum
            foreach (int field in new int[] { 8, 80, 88 })
            {
                if (BitConverter.ToUInt32(file, header + field) != BitConverter.ToUInt32(memoryHeader, header + field)) return ImageDiffers;
            }

            int count = BitConverter.ToUInt16(file, header + 6);
            int table = header + 24 + BitConverter.ToUInt16(file, header + 20);
            for (int index = 0; index < count; index++)
            {
                int section = table + index * 40;
                int virtualSize = BitConverter.ToInt32(file, section + 8);
                int virtualAddress = BitConverter.ToInt32(file, section + 12);
                int rawSize = BitConverter.ToInt32(file, section + 16);
                int rawPointer = BitConverter.ToInt32(file, section + 20);
                // IMAGE_SCN_MEM_EXECUTE
                if ((BitConverter.ToUInt32(file, section + 36) & 0x20000000) == 0 || virtualSize <= 0) continue;
                byte[] memory = Read(process, module + virtualAddress, virtualSize);
                for (int offset = 0; offset < memory.Length; offset++)
                {
                    foreach (byte[] pattern in wanted)
                    {
                        if (!Matches(memory, offset, pattern)) continue;
                        for (int i = 0; i < pattern.Length; i++)
                        {
                            // Beyond the raw data the loader fills zeros
                            byte original = offset + i < rawSize ? file[rawPointer + offset + i] : (byte)0;
                            if (original != pattern[i]) return PatchFound;
                        }
                    }
                }
            }
            return PatchMissing;
        }
        finally
        {
            CloseHandle(process);
        }
    }
}
'@

# ---- 開啟遠端桌面 ----

function Get-ProvisionRemoteDesktopPort {
    $value = Get-ProvisionRegistryValue "$ProvisionTerminalServerKey\WinStations\RDP-Tcp" 'PortNumber'
    if (-not $value.exists -or $value.kind -ne 'DWord') { Stop-Provision 1 '無法讀取遠端桌面的埠' }
    return [int]$value.data
}

function Test-ProvisionRemoteDesktopDenied {
    $policy = Get-ProvisionRegistryValue $ProvisionTerminalPolicyKey 'fDenyTSConnections'
    return $policy.exists -and [string]$policy.data -eq '1'
}

function Assert-ProvisionRemoteDesktopAllowed {
    if (Test-ProvisionRemoteDesktopDenied) {
        Stop-Provision 1 '群組原則禁止遠端桌面（fDenyTSConnections 為 1）；本專案不改寫政策，請先由管理者調整群組原則'
    }
}

function Get-ProvisionRemoteDesktopOriginal {
    return Get-ProvisionRegistryValue $ProvisionTerminalServerKey 'fDenyTSConnections'
}

# 快照是 0 時才是開啟；沒有這個值時視為關閉
function Test-ProvisionRemoteDesktopOpen {
    param([object]$Snapshot)
    return $Snapshot.exists -and $Snapshot.kind -eq 'DWord' -and [string]$Snapshot.data -eq '0'
}

function Test-ProvisionTermServiceRunning {
    return [string](Get-Service -Name 'TermService' -ErrorAction Stop).Status -eq 'Running'
}

function Start-ProvisionTermService {
    if (Test-ProvisionTermServiceRunning) { return }
    if ((Get-ProvisionRegistryValue $ProvisionTermServiceKey 'Start').data -eq '4') {
        # 停用的服務不能啟動；經由服務管理員設定才會立即生效
        $null = Invoke-ProvisionCommand 'sc.exe' @('config', 'TermService', 'start=', 'demand')
        Write-ProvisionWarning '遠端桌面服務（TermService）原本是停用，已改為手動；還原時不會改回停用'
    }
    Start-Service -Name 'TermService' -ErrorAction Stop
    (Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(60))
}

function Get-ProvisionRemoteDesktopRuleName {
    param([string]$Item)
    if ($Item -cnotmatch '\A[a-z0-9][a-z0-9-]*\z') { throw '項目名稱不正確' }
    return "provision-rdp-$Item"
}

# 不用 -Name 查詢：找不到與防火牆服務無法使用都是錯誤，不能都當成「沒有規則」
function Find-ProvisionRemoteDesktopRule {
    param([string]$Item)
    $name = Get-ProvisionRemoteDesktopRuleName $Item
    Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object { $_.Name -eq $name }
}

# 輸出規則中不符的欄位；沒有規則時輸出「不存在」，正確時不輸出
function Get-ProvisionRemoteDesktopRuleUnmet {
    param([string]$Item)
    $rules = @(Find-ProvisionRemoteDesktopRule $Item)
    if ($rules.Count -eq 0) { return '不存在' }
    $rule = $rules[0]
    $port = $rule | Get-NetFirewallPortFilter -ErrorAction Stop
    $address = $rule | Get-NetFirewallAddressFilter -ErrorAction Stop
    $application = $rule | Get-NetFirewallApplicationFilter -ErrorAction Stop
    $service = $rule | Get-NetFirewallServiceFilter -ErrorAction Stop
    $interface = $rule | Get-NetFirewallInterfaceTypeFilter -ErrorAction Stop
    $security = $rule | Get-NetFirewallSecurityFilter -ErrorAction Stop
    $checks = @(
        , @('Enabled', $rule.Enabled, 'True')
        , @('Profile', $rule.Profile, 'Any')
        , @('Direction', $rule.Direction, 'Inbound')
        , @('Action', $rule.Action, 'Allow')
        , @('Protocol', $port.Protocol, 'TCP')
        , @('LocalPort', $port.LocalPort, [string](Get-ProvisionRemoteDesktopPort))
        , @('RemotePort', $port.RemotePort, 'Any')
        , @('LocalAddress', $address.LocalAddress, 'Any')
        , @('RemoteAddress', $address.RemoteAddress, 'Any')
        , @('Program', $application.Program, 'Any')
        , @('Service', $service.Service, 'Any')
        , @('InterfaceType', $interface.InterfaceType, 'Any')
        , @('Authentication', $security.Authentication, 'NotRequired')
    )
    $checks | Where-Object { (@($_[1]) -join ',') -ne $_[2] } | ForEach-Object { $_[0] }
}

function Remove-ProvisionRemoteDesktopRule {
    param([string]$Item)
    Find-ProvisionRemoteDesktopRule $Item | Remove-NetFirewallRule -ErrorAction Stop
}

# 實測（Windows Server 2025）：移除 RDS-RD-Server 時 Windows 寫入 fDenyTSConnectionsBackup=0，重開機時據此開啟遠端桌面。
# 微軟文件沒有說明這個值；存在而與目前的設定不同時改成相同，重開機後才會維持目前的設定（research.md R9）
function Test-ProvisionRemoteDesktopBackupStale {
    $backup = Get-ProvisionRegistryValue $ProvisionTerminalServerKey 'fDenyTSConnectionsBackup'
    $now = Get-ProvisionRemoteDesktopOriginal
    return $backup.exists -and $now.exists -and $now.kind -eq 'DWord' -and [string]$backup.data -ne [string]$now.data
}

function Sync-ProvisionRemoteDesktopBackup {
    if (-not (Test-ProvisionRemoteDesktopBackupStale)) { return }
    $now = Get-ProvisionRemoteDesktopOriginal
    Set-ProvisionRegistryValue $ProvisionTerminalServerKey 'fDenyTSConnectionsBackup' 'DWord' $now.data
}

function Enable-ProvisionRemoteDesktop {
    param([string]$Item)
    $name = Get-ProvisionRemoteDesktopRuleName $Item
    Assert-ProvisionRemoteDesktopAllowed
    if (-not (Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal))) {
        Set-ProvisionRegistryValue $ProvisionTerminalServerKey 'fDenyTSConnections' 'DWord' 0
    }
    Sync-ProvisionRemoteDesktopBackup
    Start-ProvisionTermService
    if (@(Get-ProvisionRemoteDesktopRuleUnmet $Item).Count -gt 0) {
        # 這個名稱只由本專案使用，內容不符時重建
        Remove-ProvisionRemoteDesktopRule $Item
        $port = Get-ProvisionRemoteDesktopPort
        $null = New-NetFirewallRule -PolicyStore PersistentStore -Name $name -DisplayName "provision RDP $Item (TCP $port)" `
            -Enabled True -Profile Any -Direction Inbound -Action Allow -Protocol TCP -LocalPort $port -ErrorAction Stop
    }
}

function Get-ProvisionRemoteDesktopUnmet {
    param([string]$Item)
    if (Test-ProvisionRemoteDesktopDenied) { '群組原則禁止遠端桌面' }
    if (-not (Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal))) { 'fDenyTSConnections 不是 0' }
    if (-not (Test-ProvisionTermServiceRunning)) { '遠端桌面服務沒有執行' }
    $rule = @(Get-ProvisionRemoteDesktopRuleUnmet $Item)
    if ($rule.Count -gt 0) { "防火牆規則 $(Get-ProvisionRemoteDesktopRuleName $Item) 不符：$($rule -join '、')" }
}

# 套用前就開啟時不改動：accounts 可能已先還原並關閉遠端桌面，設回 0 會再次開啟（research.md R5）
function Restore-ProvisionRemoteDesktop {
    param([string]$Item, [object]$Original)
    Remove-ProvisionRemoteDesktopRule $Item
    if (-not (Test-ProvisionRemoteDesktopOpen $Original)) { Restore-ProvisionRegistryValue $Original }
    Sync-ProvisionRemoteDesktopBackup
}

function Get-ProvisionRemoteDesktopRestoreUnmet {
    param([string]$Item, [object]$Original)
    if (@(Find-ProvisionRemoteDesktopRule $Item).Count -gt 0) {
        "防火牆規則 $(Get-ProvisionRemoteDesktopRuleName $Item) 還沒有刪除"
    }
    if (-not (Test-ProvisionRemoteDesktopOpen $Original) -and -not (Test-ProvisionRegistryValue $Original)) {
        'fDenyTSConnections 與原值不同'
    }
    if (Test-ProvisionRemoteDesktopBackupStale) { 'fDenyTSConnectionsBackup 與目前的設定不同，重開機後會改變遠端桌面的設定' }
}

# 只確認本機有行程接聽這個埠，不確認是哪一個行程
function Test-ProvisionRemoteDesktopListening {
    $port = Get-ProvisionRemoteDesktopPort
    $listeners = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    return @($listeners | Where-Object { $_.Port -eq $port }).Count -gt 0
}

# ---- TermWrap 的狀態 ----

function Get-ProvisionTermWrapDirectory {
    # 不使用環境變數的值，它可由呼叫者改變
    return Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap'
}

function Test-ProvisionTermWrapConfigured {
    $value = Get-ProvisionRegistryValue "$ProvisionTermServiceKey\Parameters" 'ServiceDll'
    if (-not $value.exists) { return $false }
    $path = [Environment]::ExpandEnvironmentVariables([string]$value.data)
    return Test-ProvisionSamePath $path (Join-Path (Get-ProvisionTermWrapDirectory) 'TermWrap.dll')
}

function Initialize-ProvisionServiceMemory {
    if ($null -ne ('ProvisionServiceMemory' -as [type])) { return }
    # 編譯時的暫存檔放在受保護的目錄；使用者自己的暫存目錄可由未提升權限的程式更換內容
    $temp = Get-ProvisionTemp
    $saved = @{ TEMP = $env:TEMP; TMP = $env:TMP }
    try {
        $env:TEMP = $temp
        $env:TMP = $temp
        Add-Type -TypeDefinition $ProvisionServiceMemorySource -ErrorAction Stop
    } finally {
        $env:TEMP = $saved.TEMP
        $env:TMP = $saved.TMP
    }
}

# 生效的三個條件（research.md R8）；呼叫前已確認檔案完整。輸出 Active 與 Reason。
# 實測（Windows 10 22H2、Windows 11 24H2）：SYSTEM 可以讀取這個服務的記憶體
function Get-ProvisionTermWrapActive {
    try {
        $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='TermService'" -ErrorAction Stop
        if ($null -eq $service -or $service.State -ne 'Running' -or $service.ProcessId -eq 0) {
            return [pscustomobject]@{ Active = '否'; Reason = '遠端桌面服務沒有執行' }
        }
        if (-not (Test-ProvisionRemoteDesktopListening)) {
            return [pscustomobject]@{ Active = '否'; Reason = '遠端桌面的埠沒有接聽' }
        }
        Initialize-ProvisionServiceMemory
        $processId = [int]$service.ProcessId
        $library = Join-Path (Get-ProvisionTermWrapDirectory) 'TermWrap.dll'
        $loaded = @([ProvisionServiceMemory]::GetModulePaths($processId) | Where-Object { Test-ProvisionSamePath $_ $library })
        if ($loaded.Count -eq 0) {
            return [pscustomobject]@{ Active = '否'; Reason = '服務沒有載入 TermWrap.dll，可能還沒有重新啟動服務' }
        }
        $system = Join-Path ([Environment]::SystemDirectory) 'termsrv.dll'
        $result = [ProvisionServiceMemory]::FindPatch($processId, $system, [string[]]$ProvisionTermWrapPatches)
    } catch {
        return [pscustomobject]@{ Active = '無法確認'; Reason = "無法檢查服務：$(Get-ProvisionErrorText $_.Exception)" }
    }
    if ($result -eq [ProvisionServiceMemory]::PatchFound) { return [pscustomobject]@{ Active = '是'; Reason = '' } }
    if ($result -eq [ProvisionServiceMemory]::PatchMissing) {
        return [pscustomobject]@{ Active = '否'; Reason = '服務的記憶體沒有 TermWrap 的修改，可能不支援目前的 Windows' }
    }
    if ($result -eq [ProvisionServiceMemory]::ModuleMissing) {
        return [pscustomobject]@{ Active = '否'; Reason = '服務沒有載入 termsrv.dll' }
    }
    return [pscustomobject]@{ Active = '無法確認'; Reason = '服務載入的 termsrv.dll 與磁碟上的版本不同，可能剛更新過 Windows' }
}

function Get-ProvisionTermWrapState {
    $directory = Get-ProvisionTermWrapDirectory
    $configured = Test-ProvisionTermWrapConfigured
    $present = [IO.Directory]::Exists($directory) -and @([IO.Directory]::GetFiles($directory)).Count -gt 0
    $state = [pscustomobject]@{
        Installed = $configured -or $present; Configured = $configured
        Files = '沒有安裝'; BadFiles = @(); Active = '否'; Reason = '沒有安裝'
    }
    if (-not $state.Installed) { return $state }

    $missing = @()
    $different = @()
    foreach ($name in $ProvisionTermWrapFiles.Keys) {
        $path = Join-Path $directory $name
        if (-not [IO.File]::Exists($path)) {
            $missing += $name
        } elseif ((Get-ProvisionFileHash $path) -cne $ProvisionTermWrapFiles[$name].Sha256) {
            $different += $name
        }
    }
    if ($missing.Count -gt 0) {
        $state.Files = '遺失'
        $state.BadFiles = $missing
        $state.Reason = 'TermWrap 的檔案遺失'
    } elseif ($different.Count -gt 0) {
        $state.Files = '內容不符'
        $state.BadFiles = $different
        $state.Reason = 'TermWrap 的檔案內容不符'
    } else {
        $state.Files = '完整'
        $active = Get-ProvisionTermWrapActive
        $state.Active = $active.Active
        $state.Reason = $active.Reason
    }
    return $state
}

# ---- 工作階段主機的狀態 ----

# 還沒有重開機時角色的狀態與實際的模式不同。實測：安裝後、重開機前 InstallState 已是 Installed
# 省略 Name 時是全部功能。剛開機時元件服務可能還不能使用（實測 Windows Server 2025：DISM 0xc0040009），所以重試
function Get-ProvisionWindowsFeature {
    param([string[]]$Name = @('*'))
    for ($attempt = 1; ; $attempt++) {
        try {
            return @(Get-WindowsFeature -Name $Name -ErrorAction Stop)
        } catch {
            if ($attempt -ge 6) { throw }
        }
        Start-Sleep -Seconds 10
    }
}

function Get-ProvisionSessionHostRole {
    param([bool]$IsApplicationServer)
    $features = @(Get-ProvisionWindowsFeature 'RDS-RD-Server')
    if ($features.Count -ne 1) { throw '無法讀取 RDS-RD-Server 的安裝狀態' }
    $install = [string]$features[0].InstallState
    if (@('InstallPending', 'UninstallPending') -contains $install) { return '等待重開機' }
    $installed = $install -eq 'Installed'
    if ($installed -ne $IsApplicationServer) { return '等待重開機' }
    if ($installed) { return '是' }
    return '否'
}

# 服務實際使用的授權伺服器。實測：沒有設定時 ReturnValue 是 0，清單是空的
function Get-ProvisionActiveLicenseServer {
    param([object]$Setting)
    $result = Invoke-CimMethod -InputObject $Setting -MethodName 'GetSpecifiedLicenseServerList' -ErrorAction Stop
    if ($result.ReturnValue -ne 0) { throw "無法讀取授權伺服器，代碼是 $($result.ReturnValue)" }
    $list = $result.PSObject.Properties['SpecifiedLSList']
    if ($null -ne $list) { $list.Value | Where-Object { $_ } | ForEach-Object { [string]$_ } }
}

# 政策機碼的授權伺服器。群組原則寫入的是以逗號分隔的字串；多字串也接受
function Get-ProvisionPolicyLicenseServer {
    $value = Get-ProvisionRegistryValue $ProvisionTerminalPolicyKey 'LicenseServers'
    if (-not $value.exists) { return }
    foreach ($line in @($value.data)) {
        ([string]$line).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    }
}

function Get-ProvisionSessionHostState {
    $settings = @(Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName 'Win32_TerminalServiceSetting' -ErrorAction Stop)
    if ($settings.Count -ne 1) { throw '無法讀取遠端桌面服務的設定' }
    $setting = $settings[0]
    # 1 是應用程式模式，0 是只供管理的遠端桌面
    $isApplicationServer = [string]$setting.TerminalServerMode -eq '1'
    $role = Get-ProvisionSessionHostRole $isApplicationServer

    if ($isApplicationServer) {
        $mode = [string]$setting.LicensingType
        $servers = @(Get-ProvisionActiveLicenseServer $setting)
    } else {
        $mode = [string](Get-ProvisionRegistryValue $ProvisionTerminalPolicyKey 'LicensingMode').data
        $servers = @(Get-ProvisionPolicyLicenseServer)
    }
    $licensing = if ($mode -eq '2') { '每裝置' } elseif ($mode -eq '4') { '每使用者' } else { '沒有設定' }

    # 政策優先；兩處都沒有設定時，Windows 限制每個使用者一個工作階段
    $single = Get-ProvisionRegistryValue $ProvisionTerminalPolicyKey 'fSingleSessionPerUser'
    if (-not $single.exists) { $single = Get-ProvisionRegistryValue $ProvisionTerminalServerKey 'fSingleSessionPerUser' }
    $multiple = if ($single.exists -and [string]$single.data -eq '0') { '允許' } else { '不允許' }

    return [pscustomobject]@{
        Role = $role; LicensingMode = $licensing; LicenseServers = [string[]]$servers; MultipleSessions = $multiple
    }
}
