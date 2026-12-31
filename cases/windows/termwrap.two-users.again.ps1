# 兩人連線中再次套用：標明略過，服務沒有重新啟動，兩人仍在原本的工作階段且使用中（US3-8）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$script = Join-Path (Split-Path $PSScriptRoot) 'termwrap.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class CaseSession
{
    [DllImport("wtsapi32.dll", EntryPoint = "WTSQuerySessionInformationW", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool WTSQuerySessionInformation(IntPtr server, int id, int kind, out IntPtr buffer, out int size);

    [DllImport("wtsapi32.dll")]
    private static extern void WTSFreeMemory(IntPtr memory);

    // 8 is WTSConnectState, 0 is WTSActive
    public static bool IsActive(int id)
    {
        IntPtr buffer;
        int size;
        if (!WTSQuerySessionInformation(IntPtr.Zero, id, 8, out buffer, out size)) { throw new Win32Exception(); }
        try { return Marshal.ReadInt32(buffer) == 0; }
        finally { WTSFreeMemory(buffer); }
    }
}
'@

function Wait-Until {
    param([int]$Seconds, [scriptblock]$Test)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $found = & $Test
        if ($found -or $watch.Elapsed.TotalSeconds -ge $Seconds) { return $found }
        Start-Sleep -Seconds 2
    }
}

# 使用者桌面所在工作階段的 winlogon，工作階段存在期間不會更換；桌面還沒出現時不輸出
function Get-LogonProcess {
    param([string]$Sid)
    foreach ($desktop in @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop)) {
        $owner = Invoke-CimMethod -InputObject $desktop -MethodName 'GetOwnerSid' -ErrorAction SilentlyContinue
        if ($null -eq $owner -or $owner.ReturnValue -ne 0 -or $owner.Sid -ne $Sid) { continue }
        $filter = "Name='winlogon.exe' AND SessionId=$($desktop.SessionId)"
        $logon = @(Get-CimInstance -ClassName Win32_Process -Filter $filter -ErrorAction Stop)
        if ($logon.Count -gt 0) { return $logon[0] }
    }
}

function Get-ProcessKey {
    param([object]$Process)
    return "$($Process.ProcessId)|$($Process.CreationDate.Ticks)"
}

function Get-ServiceKey {
    $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='TermService'" -ErrorAction Stop
    if ($service.State -ne 'Running') { throw '遠端桌面服務沒有執行' }
    return Get-ProcessKey (Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$($service.ProcessId)" -ErrorAction Stop)
}

function Invoke-TermWrap {
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $script apply 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "再次套用的結束碼是 ${LASTEXITCODE}：`n$output" }
    return $output
}

$before = @{}
foreach ($user in 'alice', 'bob') {
    $sid = (Get-LocalUser -Name $user -ErrorAction Stop).SID.Value
    $logon = Wait-Until 180 { Get-LogonProcess $sid }
    if (-not $logon) { throw "$user 的桌面沒有出現" }
    if (-not [CaseSession]::IsActive($logon.SessionId)) { throw "前置不符：$user 的工作階段不是使用中" }
    $before[$user] = $logon
}
$service = Get-ServiceKey

$output = Invoke-TermWrap
if ($output -notmatch '(?m)^略過：' -or $output -match '(?m)^成功：') { throw "應該標明略過：`n$output" }

# 連線中斷可能稍晚才反映在工作階段的狀態
Start-Sleep -Seconds 10
if ((Get-ServiceKey) -cne $service) { throw '再次套用時重新啟動了遠端桌面服務' }
foreach ($user in 'alice', 'bob') {
    $filter = "Name='winlogon.exe' AND ProcessId=$($before[$user].ProcessId)"
    $now = @(Get-CimInstance -ClassName Win32_Process -Filter $filter -ErrorAction Stop)
    if ($now.Count -ne 1 -or (Get-ProcessKey $now[0]) -cne (Get-ProcessKey $before[$user])) { throw "再次套用後 $user 的工作階段已結束" }
    if (-not [CaseSession]::IsActive($before[$user].SessionId)) { throw "再次套用後 $user 的連線中斷" }
}
exit 0
