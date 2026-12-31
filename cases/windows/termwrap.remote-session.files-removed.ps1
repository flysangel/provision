# 安裝後 TermWrap 的檔案才消失：還原仍能在本機完成並回到套用前的狀態（Edge）。檔案由這裡刪除，不是真正的防毒攔截
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$case = 'HKEY_LOCAL_MACHINE\SOFTWARE\provision-case'
$directory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap'

function Invoke-Script {
    param([string]$Name, [string[]]$Arguments = @())
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage $Name) @Arguments 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "$Name $Arguments 的結束碼是 ${LASTEXITCODE}：`n$output" }
    return $output
}

# 服務的行程可能較晚才放開檔案
function Remove-Library {
    param([string]$Path)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ([IO.File]::Exists($Path)) {
        try {
            [IO.File]::Delete($Path)
        } catch {
            if ($watch.Elapsed.TotalSeconds -ge 60) { throw "前置不符：無法刪除 $Path" }
            Start-Sleep -Milliseconds 500
        }
    }
}

$output = Invoke-Script 'termwrap.ps1' 'apply'
if ($output -notmatch '(?m)^成功：') { throw "套用沒有回報成功：`n$output" }

# 使用中的檔案不能刪除，所以先停止服務
Stop-Service -Name 'TermService' -Force -ErrorAction Stop
(Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
foreach ($name in 'TermWrap.dll', 'Zydis.dll') {
    if (-not [IO.File]::Exists("$directory\$name")) { throw "前置不符：套用後沒有 $name" }
    Remove-Library "$directory\$name"
}

$output = Invoke-Script 'termwrap.ps1' 'restore'
if ($output -notmatch '(?m)^成功：') { throw "還原沒有回報成功：`n$output" }
$state = @((Invoke-Script 'termwrap.verify.ps1') -split "`n" | Where-Object { $_ -like 'state: *' }) -join "`n"
$expected = [string][Microsoft.Win32.Registry]::GetValue($case, 'State', '')
if ($state -cne $expected) { throw "還原後的狀態與套用前不同，預期：`n$expected`n實際：`n$state" }
$hash = (Get-FileHash -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll') -Algorithm SHA256 -ErrorAction Stop).Hash
if ($hash -ne [string][Microsoft.Win32.Registry]::GetValue($case, 'TermsrvSha256', '')) { throw '還原後磁碟上的 termsrv.dll 不同' }
if (Test-Path -LiteralPath $directory) { throw '還原後 TermWrap 的目錄仍存在' }
if ([string](Get-Service -Name 'TermService' -ErrorAction Stop).Status -ne 'Running') { throw '還原後遠端桌面服務沒有執行' }
exit 0
