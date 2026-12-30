# 無人安裝完成後，第一次登入時執行一次：安裝代理程式，並讓之後每次開機都自動登入桌面。
# 只在建立底層時使用。這個流程沒有在 Windows 執行過，全部待確認
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = 'C:\provision-agent'
$system = [Environment]::SystemDirectory
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '需要系統管理員權限' }

# 內容會以 SYSTEM 執行，所以只允許 SYSTEM 與 Administrators
[void][IO.Directory]::CreateDirectory($root)
$null = & "$system\icacls.exe" $root /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F'
if ($LASTEXITCODE -ne 0) { throw '無法設定代理程式目錄的權限' }
foreach ($name in 'agent.ps1', 'runner.ps1') { [IO.File]::Copy((Join-Path $PSScriptRoot $name), "$root\$name", $true) }

# 快速啟動不會重新載入核心
Set-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' `
    -Type DWord -Value 0

# 沒有次數限制的自動登入；密碼的有效期限（預設 42 天）比底層的使用期限短，所以設為永不過期
$winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Remove-ItemProperty -LiteralPath $winlogon -Name 'AutoLogonCount' -ErrorAction SilentlyContinue
Set-ItemProperty -LiteralPath $winlogon -Name 'AutoAdminLogon' -Type String -Value '1'
Set-LocalUser -Name $env:USERNAME -PasswordNeverExpires $true

$powershell = Join-Path $system 'WindowsPowerShell\v1.0\powershell.exe'
$action = New-ScheduledTaskAction -Execute $powershell `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File $root\agent.ps1"
$account = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
# 沒有執行時限；預設的優先順序較低，受測腳本會跟著變慢
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -Priority 4
$null = Register-ScheduledTask -TaskName 'provision-agent' -Action $action -Principal $account -Settings $settings `
    -Trigger (New-ScheduledTaskTrigger -AtStartup) -Force -ErrorAction Stop
# 安裝階段到此結束；維護者的機器收到代理程式的訊息後接手
Start-ScheduledTask -TaskName 'provision-agent' -ErrorAction Stop
exit 0
