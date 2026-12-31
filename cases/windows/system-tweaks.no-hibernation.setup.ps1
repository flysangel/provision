# 不支援休眠：略過該步驟、不改休眠設定，其他步驟仍套用並可還原。
# VM 可能支援休眠，所以在複本中把判斷結果換成不支援；真正不支援的 VM 由 clean 案例涵蓋整個流程
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$stage = Split-Path $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding $false
$powershell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

# 以 UTF-8 讀取輸出，不受主控台編碼影響；錯誤直接寫到 stderr
function Invoke-Script {
    param([string]$Path, [string]$Arguments = '')
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $powershell
    $info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Path`" $Arguments"
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.StandardOutputEncoding = $utf8
    $process = [Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { throw "$Path $Arguments 的結束碼為 $($process.ExitCode)：$output" }
    return $output
}

function Get-State {
    return @((Invoke-Script (Join-Path $stage 'system-tweaks.verify.ps1')) -split '\r?\n' | Where-Object { $_ -like 'state: *' })
}

# 複本的內容與該版不同；同一目錄有 VERSION 與 SHA256SUMS 時視為整包，不會改執行該版
$directory = Join-Path "$env:SystemRoot\Temp" ('system-tweaks-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($directory)
$script = Join-Path $directory 'system-tweaks.ps1'
$content = [IO.File]::ReadAllText((Join-Path $stage 'system-tweaks.ps1'))
$changed = $content.Replace('return $capabilities[6] -ne 0', 'return $false')
if ($changed -ceq $content) { throw '找不到要替換的休眠判斷' }
[IO.File]::WriteAllText($script, $changed, (New-Object System.Text.UTF8Encoding $true))
[IO.File]::WriteAllText((Join-Path $directory 'VERSION'), "0.0.1`n指定`n", $utf8)
[IO.File]::WriteAllText((Join-Path $directory 'SHA256SUMS'), '', $utf8)
$env:PROVISION_VERSION = ''

# 先讓休眠是啟用的，才看得出沒有被改動
if ((Get-State) -contains 'state: hibernate.supported=True') {
    # 用戶端版本原本就是啟用的，這時 powercfg 不會寫入 HibernateEnabled，所以先停用再啟用
    foreach ($mode in 'off', 'on') {
        & "$env:SystemRoot\System32\powercfg.exe" /hibernate $mode
        if ($LASTEXITCODE -ne 0) { throw "powercfg /hibernate $mode 失敗，結束碼為 $LASTEXITCODE" }
    }
} else {
    [Microsoft.Win32.Registry]::SetValue('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Power', 'HibernateEnabled', 1, 'DWord')
}
$before = @(Get-State)
if ($before -notcontains 'state: hibernate.enabled=DWord:1') { throw '前置的休眠設定沒有生效' }

$output = Invoke-Script $script 'apply'
if ($output -notlike '*略過：這台機器不支援休眠*' -or $output -notlike '*成功：*') { throw "套用的輸出不符：$output" }
$applied = @(Get-State)
$hibernate = @($before | Where-Object { $_ -like 'state: hibernate.*' })
if (@($hibernate | Where-Object { $applied -notcontains $_ }).Count -gt 0) { throw '不支援休眠時仍改動了休眠設定' }
if ($applied -notcontains 'state: explorer.HideRecentJumplists=DWord:1' -or
    @($applied | Where-Object { $_ -like 'state: pagefile.setting=MultiString:1:*pagefile.sys 128 512' }).Count -ne 1) {
    throw '其他步驟沒有套用'
}

$output = Invoke-Script $script 'restore'
if ($output -notlike '*成功：*') { throw "還原的輸出不符：$output" }
if ((@(Get-State) -join "`n") -cne ($before -join "`n")) { throw '還原後的狀態與套用前不同' }
exit 0
