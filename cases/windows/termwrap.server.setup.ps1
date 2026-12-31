# Windows Server：不論有沒有確認風險，都在改動前以 3 停止並指向 rds-host（US3-10、FR-009、FR-017）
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
    $result = Invoke-Script 'termwrap.verify.ps1'
    if ($result.Code -ne 0) { throw "無法讀回狀態：$($result.Text)" }
    $lines = @($result.Text -split "`n" | Where-Object { $_ -like 'state: *' })
    if ($lines.Count -eq 0) { throw '驗證腳本沒有輸出狀態' }
    return $lines -join "`n"
}

function Assert-Rejected {
    param([string]$Label)
    $before = Get-State
    $result = Invoke-Script 'termwrap.ps1' 'apply'
    if ($result.Code -ne 3) { throw "${Label}：結束碼應該是 3，實際是 $($result.Code)：`n$($result.Text)" }
    if (-not $result.Text.Contains('rds-host')) { throw "${Label}：沒有指向 rds-host：`n$($result.Text)" }
    $after = Get-State
    if ($after -cne $before) { throw "${Label}：拒絕之後系統的狀態不同：`n$after" }
    $status = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\termwrap', 'Status', '')
    if ($status) { throw "${Label}：留下狀態 $status" }
    if (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap')) { throw "${Label}：留下 TermWrap 的目錄" }
}

if ($env:PROVISION_TERMWRAP_ACCEPT_RISK -cne 'yes') { throw '前置不符：案例沒有帶入風險確認' }
Assert-Rejected '已確認風險'
Remove-Item -LiteralPath 'Env:PROVISION_TERMWRAP_ACCEPT_RISK'
Assert-Rejected '沒有確認風險'
exit 0
