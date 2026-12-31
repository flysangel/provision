# 不帶風險確認也能還原：狀態與 termsrv.dll 和套用前相同，檔案已移除（US3-9、FR-011）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

Remove-Item -LiteralPath 'Env:PROVISION_TERMWRAP_ACCEPT_RISK'
$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$case = 'HKEY_LOCAL_MACHINE\SOFTWARE\provision-case'

function Invoke-Script {
    param([string]$Name, [string[]]$Arguments = @())
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $Name) @Arguments 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "$Name $Arguments 的結束碼是 ${LASTEXITCODE}：`n$output" }
    return $output
}

$output = Invoke-Script 'termwrap.ps1' 'restore'
if ($output -notmatch '(?m)^成功：') { throw "沒有回報成功：`n$output" }

$state = @((Invoke-Script 'termwrap.verify.ps1') -split "`n" | Where-Object { $_ -like 'state: *' }) -join "`n"
$expected = [string][Microsoft.Win32.Registry]::GetValue($case, 'State', '')
if ($state -cne $expected) { throw "還原後的狀態與套用前不同，預期：`n$expected`n實際：`n$state" }
$hash = (Get-FileHash -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll') -Algorithm SHA256 -ErrorAction Stop).Hash
if ($hash -ne [string][Microsoft.Win32.Registry]::GetValue($case, 'TermsrvSha256', '')) { throw '還原後磁碟上的 termsrv.dll 不同' }
if (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap')) { throw '還原後 TermWrap 的目錄仍存在' }
exit 0
