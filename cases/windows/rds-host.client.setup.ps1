# Windows 10／11 在改動前以 3 停止並指向 termwrap，系統的狀態不變（US3-17、FR-017）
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
    return [pscustomobject]@{ Code = $LASTEXITCODE; Text = $output }
}

function Get-State {
    $result = Invoke-Script 'rds-host.verify.ps1'
    if ($result.Code -ne 0) { throw "無法讀回狀態：`n$($result.Text)" }
    $states = @($result.Text -split "`n" | Where-Object { $_ -like 'state: *' }) -join "`n"
    if (-not $states) { throw "驗證腳本沒有輸出狀態：`n$($result.Text)" }
    return $states
}

$before = Get-State
$result = Invoke-Script 'rds-host.ps1' @('apply')
if ($result.Code -ne 3) { throw "結束碼應該是 3，實際是 $($result.Code)：`n$($result.Text)" }
# 錯誤輸出重新導向時可能折行，去掉空白再比對
if (($result.Text -replace '\s+', '') -notmatch 'termwrap') { throw "沒有指向 termwrap：`n$($result.Text)" }
$status = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\rds-host', 'Status', '')
if ($status) { throw "留下狀態 $status" }
$after = Get-State
if ($after -cne $before) { throw "拒絕之後系統的狀態不同，之前：`n$before`n之後：`n$after" }
exit 0
