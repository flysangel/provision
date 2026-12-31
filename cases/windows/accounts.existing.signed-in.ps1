# 要刪除的 dave 正在登入：還原以 1 停止，不刪除帳號也不改群組（US1-6）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Accounts {
    param([int]$Code, [string]$Action)
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts $Action 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne $Code) { throw "$Action 的結束碼應該是 $Code，實際是 ${LASTEXITCODE}：`n$output" }
}

function Test-Member {
    param([string]$Group, [string]$Sid)
    return @(Get-LocalGroupMember -SID $Group -ErrorAction Stop | ForEach-Object { $_.SID.Value }) -contains $Sid
}

$dave = (Get-LocalUser -Name 'dave' -ErrorAction Stop).SID.Value
if ([Microsoft.Win32.Registry]::Users.GetSubKeyNames() -notcontains $dave) { throw '前置不符：dave 沒有登入' }
Invoke-Accounts 1 'restore'

foreach ($name in 'carol', 'dave') {
    $sid = (Get-LocalUser -Name $name -ErrorAction Stop).SID.Value
    foreach ($group in 'S-1-5-32-544', 'S-1-5-32-555') {
        if (-not (Test-Member $group $sid)) { throw "停止之後 $name 不在群組 $group" }
    }
}
$status = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\accounts', 'Status', '')
if ($status -cne 'applied') { throw "停止之後的狀態應該是 applied，實際是「$status」" }
exit 0
