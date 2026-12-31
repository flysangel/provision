# 以 SYSTEM 註冊登入設定；alice 在註冊之前建立，bob 在註冊之後（US2-3、US2-6）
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

# 使用測試密碼的一般使用者
function New-CaseAccount {
    param([string]$Name)
    $variable = "Env:PROVISION_$($Name.ToUpperInvariant())_PASSWORD"
    $env:PROVISION_ACCOUNTS = "[{`"name`": `"$Name`", `"groups`": []}]"
    Set-Item -LiteralPath $variable -Value $password
    try {
        Invoke-Script 'accounts.ps1' 'apply'
    } finally {
        Remove-Item -LiteralPath 'Env:PROVISION_ACCOUNTS', $variable
    }
}

if (-not [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) { throw '前置不符：不是以 SYSTEM 執行' }
New-CaseAccount 'alice'
Invoke-Script 'logon-settings.ps1' 'apply'
New-CaseAccount 'bob'
exit 0
