# 判斷預設密碼時，失敗登入次數每次改密碼最多加 1；鎖定門檻是 3 時不嘗試，所以不增加（FR-003）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$accounts = Join-Path (Split-Path $PSScriptRoot) 'accounts.ps1'
$system = [Environment]::SystemDirectory
$powershell = Join-Path $system 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Accounts {
    param([string]$Action)
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $accounts $Action 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "$Action 的結束碼是 ${LASTEXITCODE}：`n$output" }
    return $output
}

function New-Secret {
    return 'Aa1-' + [Guid]::NewGuid().ToString('N')
}

function Set-Password {
    param([string]$Text)
    Set-LocalUser -Name 'bigred' -Password (ConvertTo-SecureString -String $Text -AsPlainText -Force) -ErrorAction Stop
}

function Get-FailedCount {
    $user = [ADSI]'WinNT://./bigred,user'
    return [int]$user.PSBase.InvokeGet('BadPasswordAttempts')
}

# 套用一次，核對失敗次數增加多少與是否提醒
function Assert-Apply {
    param([string]$Label, [int]$Increase, [bool]$Notice = $false)
    $before = Get-FailedCount
    $output = Invoke-Accounts 'apply'
    $change = (Get-FailedCount) - $before
    if ($change -ne $Increase) { throw "${Label}：失敗次數應該增加 $Increase，實際增加 $change" }
    if (($output -match '(?m)^提醒：') -ne $Notice) { throw "${Label}：提醒不符：`n$output" }
}

# 一開始就不是公開預設值：曾用過的密碼可能不計入失敗次數
$env:PROVISION_BIGRED_PASSWORD = New-Secret
try {
    $null = Invoke-Accounts 'apply'
} finally {
    Remove-Item -LiteralPath 'Env:PROVISION_BIGRED_PASSWORD'
}
Assert-Apply '沒有改密碼' 0

# 門檻是系統的預設值：0（不鎖定）或 10
foreach ($round in 1, 2) {
    Set-Password (New-Secret)
    Assert-Apply "第 $round 次改密碼後" 1
    Assert-Apply "第 $round 次改密碼後重跑" 0
}

$null = & "$system\net.exe" accounts /lockoutthreshold:3
if ($LASTEXITCODE -ne 0) { throw '無法設定帳號鎖定門檻' }
Set-Password (New-Secret)
Assert-Apply '門檻是 3' 0
exit 0
