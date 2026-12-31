# 套用前就有的 carol（只在 Users）與由本專案建立的 dave，兩者都指定為管理員；carol 沒有帶入密碼，所以不變（FR-004）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$password = $env:PROVISION_TEST_PASSWORD
# 這個名稱也符合 PROVISION_<帳號>_PASSWORD，留著會被當成多出的密碼變數
Remove-Item -LiteralPath 'Env:PROVISION_TEST_PASSWORD'
$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Accounts {
    param([string]$Action)
    $ErrorActionPreference = 'Continue'
    # Users 是 carol 原本就有的群組，還原時不可移除
    $env:PROVISION_ACCOUNTS = '[{"name": "carol", "groups": ["S-1-5-32-544", "S-1-5-32-545"]}, {"name": "dave", "groups": ["S-1-5-32-544"]}]'
    $env:PROVISION_DAVE_PASSWORD = $password
    try {
        $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts $Action 2>&1 |
                ForEach-Object { [string]$_ }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        Remove-Item -LiteralPath 'Env:PROVISION_ACCOUNTS', 'Env:PROVISION_DAVE_PASSWORD'
    }
    if ($output.Contains($password)) { throw '輸出含有密碼' }
    if ($code -ne 0) { throw "$Action 的結束碼是 ${code}：`n$output" }
    return $output
}

function Test-Member {
    param([string]$Group, [string]$Sid)
    return @(Get-LocalGroupMember -SID $Group -ErrorAction Stop | ForEach-Object { $_.SID.Value }) -contains $Sid
}

$secret = ConvertTo-SecureString -String ('Aa1-' + [Guid]::NewGuid().ToString('N')) -AsPlainText -Force
$null = New-LocalUser -Name 'carol' -Password $secret -PasswordNeverExpires -ErrorAction Stop
Add-LocalGroupMember -SID 'S-1-5-32-545' -Member 'carol' -ErrorAction Stop
$before = Get-LocalUser -Name 'carol' -ErrorAction Stop

$output = Invoke-Accounts 'apply'
if ($output -notmatch '(?m)^成功：') { throw "沒有回報成功：`n$output" }
if ($output -match '(?m)^提醒：') { throw "沒有帳號使用公開預設密碼，不應該提醒：`n$output" }
$after = Get-LocalUser -Name 'carol' -ErrorAction Stop
if ($after.SID.Value -ne $before.SID.Value) { throw 'carol 被重新建立' }
if ($after.PasswordLastSet -ne $before.PasswordLastSet) { throw '沒有帶入密碼卻更動了 carol 的密碼' }
foreach ($user in $after, (Get-LocalUser -Name 'dave' -ErrorAction Stop)) {
    foreach ($group in 'S-1-5-32-544', 'S-1-5-32-555') {
        if (-not (Test-Member $group $user.SID.Value)) { throw "$($user.Name) 不在群組 $group" }
    }
}
exit 0
