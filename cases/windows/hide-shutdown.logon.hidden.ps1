# alice 登入後，工作階段內讀到的政策是隱藏關機選項；接著還原（US4-1）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Script {
    param([string]$Name, [string]$Action)
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $Name) $Action 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    $code = $LASTEXITCODE
    if ($output.Contains($password)) { throw '輸出含有密碼' }
    if ($code -ne 0) { throw "$Name $Action 的結束碼是 ${code}：`n$output" }
    if ($output -notmatch '(?m)^成功：') { throw "$Name $Action 沒有回報成功：`n$output" }
}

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
if ($policy -eq '0') { throw '套用後 alice 的工作階段沒有讀到隱藏關機選項的政策' }
Invoke-Script 'hide-shutdown.ps1' 'restore'
exit 0
