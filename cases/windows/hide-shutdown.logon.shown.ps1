# 還原後 alice 再次登入：工作階段內的政策回到沒有隱藏（US4-2）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

# 在 alice 的工作階段內向 Shell 詢問政策：非 0 表示關機選項已隱藏。
# 每次都用新的行程，因為 Shell 在行程內快取政策；結果寫在 alice 的登錄
function Get-ShellPolicy {
    $user = 'alice'
    $sid = (Get-LocalUser -Name $user -ErrorAction Stop).SID.Value
    $id = [guid]::NewGuid().ToString('N')
    # 2 是 REST_NOCLOSE
    $program = @"
Add-Type -Namespace Case -Name Shell -MemberDefinition '[DllImport("shell32.dll")] public static extern uint SHRestricted(uint rest);'
[Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Software\provision-case', '$id', [string][Case.Shell]::SHRestricted(2), 'String')
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($program))
    $powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $action = New-ScheduledTaskAction -Execute $powershell -Argument "-NoProfile -NonInteractive -EncodedCommand $encoded"
    $principal = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\$user" -LogonType Interactive
    Register-ScheduledTask -TaskName $id -Action $action -Principal $principal -ErrorAction Stop | Out-Null
    try {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        # 桌面還沒準備好時工作可能無法啟動，所以重複啟動；執行中再啟動不會有第二個
        while ($watch.Elapsed.TotalSeconds -lt 180) {
            Start-ScheduledTask -TaskName $id -ErrorAction SilentlyContinue
            foreach ($attempt in 1..10) {
                Start-Sleep -Seconds 2
                $result = [string][Microsoft.Win32.Registry]::GetValue("HKEY_USERS\$sid\Software\provision-case", $id, '')
                if ($result) { return $result }
            }
        }
        throw "$user 的工作階段內沒有回報政策"
    } finally {
        Unregister-ScheduledTask -TaskName $id -Confirm:$false -ErrorAction SilentlyContinue
    }
}

$policy = Get-ShellPolicy
if ($policy -ne '0') { throw "還原後 alice 的工作階段仍讀到隱藏關機選項的政策（$policy）" }
exit 0
