# 建立管理員 alice 與一般使用者 bob，並記下套用 TermWrap 之前的狀態與 termsrv.dll 的雜湊，供之後的步驟比對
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
    param([string]$Name, [string[]]$Arguments = @())
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $Name) @Arguments 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    $code = $LASTEXITCODE
    if ($output.Contains($password)) { throw '輸出含有密碼' }
    if ($code -ne 0) { throw "$Name $Arguments 的結束碼是 ${code}：`n$output" }
    return $output
}

$env:PROVISION_ACCOUNTS = '[{"name": "alice", "groups": ["S-1-5-32-544"]}, {"name": "bob", "groups": []}]'
$env:PROVISION_ALICE_PASSWORD = $password
$env:PROVISION_BOB_PASSWORD = $password
try {
    $output = Invoke-Script 'accounts.ps1' 'apply'
} finally {
    Remove-Item -LiteralPath 'Env:PROVISION_ACCOUNTS', 'Env:PROVISION_ALICE_PASSWORD', 'Env:PROVISION_BOB_PASSWORD'
}
if ($output -notmatch '(?m)^成功：') { throw "accounts.ps1 沒有回報成功：`n$output" }

$state = @((Invoke-Script 'termwrap.verify.ps1') -split "`n" | Where-Object { $_ -like 'state: *' }) -join "`n"
if (-not $state) { throw '驗證腳本沒有輸出狀態' }
$hash = (Get-FileHash -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll') -Algorithm SHA256 -ErrorAction Stop).Hash
$case = 'HKEY_LOCAL_MACHINE\SOFTWARE\provision-case'
[Microsoft.Win32.Registry]::SetValue($case, 'State', $state, 'String')
[Microsoft.Win32.Registry]::SetValue($case, 'TermsrvSha256', $hash, 'String')
exit 0
