# 確認風險後套用：回報成功且已生效，磁碟上的 termsrv.dll 不變（US3-2、FR-010）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Invoke-Script {
    param([string]$Name, [string[]]$Arguments = @())
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $Name) @Arguments 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "$Name $Arguments 的結束碼是 ${LASTEXITCODE}：`n$output" }
    return $output
}

$output = Invoke-Script 'termwrap.ps1' 'apply'
if ($output -notmatch '(?m)^成功：') { throw "沒有回報成功：`n$output" }
$null = Invoke-Script 'termwrap.verify.ps1' '-Expect', 'applied'

$hash = (Get-FileHash -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll') -Algorithm SHA256 -ErrorAction Stop).Hash
$expected = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision-case', 'TermsrvSha256', '')
if ($hash -ne $expected) { throw '套用後磁碟上的 termsrv.dll 不同' }
exit 0
