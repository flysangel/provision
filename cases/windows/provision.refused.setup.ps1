# 不支援的版次與沒有系統管理員權限時，在改動前拒絕；單支腳本與整批入口都要符合。
# 會改變 EditionID 並建立帳號，只能在用完即丟的 VM 執行
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$verify = Join-Path $stage 'windows-update.verify.ps1'

# 執行腳本並核對結束碼；回傳 stdout 與 stderr
function Invoke-Script {
    param([int]$Code, [string]$File, [string[]]$Arguments = @())
    $ErrorActionPreference = 'Continue'
    $output = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $File @Arguments 2>&1 |
            ForEach-Object { [string]$_ }) -join "`n"
    if ($LASTEXITCODE -ne $Code) { throw "$File $Arguments 的結束碼應該是 $Code，實際是 ${LASTEXITCODE}：`n$output" }
    return $output
}

function Assert-Text {
    param([string]$Output, [string]$Expected)
    if (-not $Output.Contains($Expected)) { throw "輸出應該包含「$Expected」：`n$Output" }
}

function Assert-Unchanged {
    foreach ($path in 'HKLM:\SOFTWARE\provision', (Join-Path $env:ProgramData 'provision')) {
        if (Test-Path -LiteralPath $path) { throw "拒絕後不應該有 $path" }
    }
    if ((Invoke-Script 0 $verify) -cne $before) { throw '拒絕後的設定與執行前不同' }
}

$before = Invoke-Script 0 $verify
$runs = [ordered]@{ 'provision.ps1' = @('apply'); 'windows-update.ps1' = @('apply') }

# 1. 不支援的版次（家用版）
$systemKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$edition = (Get-ItemProperty -LiteralPath $systemKey).EditionID
Set-ItemProperty -LiteralPath $systemKey -Name 'EditionID' -Value 'Core'
try {
    foreach ($name in $runs.Keys) {
        Assert-Text (Invoke-Script 3 (Join-Path $stage $name) $runs[$name]) '錯誤：不支援的系統版本或版次'
    }
} finally {
    Set-ItemProperty -LiteralPath $systemKey -Name 'EditionID' -Value $edition
}
Assert-Unchanged

# 2. 一般使用者。SYSTEM 不能直接以其他帳號啟動程式，所以使用排程工作。
#    一般使用者預設沒有「以批次工作登入」的權限；Performance Log Users（S-1-5-32-559）有，且不是管理員（待確認）
# 不能與電腦名稱 provision-test 相同，否則 Windows 把它解析成電腦而找不到帳號
$user = 'provision-case'
$password = "aA1!$([Guid]::NewGuid().ToString('N'))"
$directory = Join-Path $env:SystemDrive "provision-case-$([Guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $directory
$null = & (Join-Path ([Environment]::SystemDirectory) 'icacls.exe') $directory /grant '*S-1-5-32-545:(OI)(CI)M'
if ($LASTEXITCODE -ne 0) { throw '無法設定測試目錄的權限' }
$null = New-LocalUser -Name $user -Password (ConvertTo-SecureString $password -AsPlainText -Force)
try {
    foreach ($group in 'S-1-5-32-545', 'S-1-5-32-559') { Add-LocalGroupMember -SID $group -Member $user }
    foreach ($name in $runs.Keys) {
        $label = [IO.Path]::GetFileNameWithoutExtension($name)
        Copy-Item -LiteralPath (Join-Path $stage $name) -Destination $directory
        # 結束碼最後才寫入並改名，讀到它時輸出已經完整
        $command = @(
            '@echo off'
            "`"$powershell`" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"%~dp0$name`" $($runs[$name]) >`"%~dp0$label.txt`" 2>&1"
            ">`"%~dp0$label.part`" echo %ERRORLEVEL%"
            "ren `"%~dp0$label.part`" `"$label.code`""
        ) -join "`r`n"
        [IO.File]::WriteAllText("$directory\$label.cmd", "$command`r`n", [Text.Encoding]::ASCII)
        $action = New-ScheduledTaskAction -Execute "$directory\$label.cmd"
        $task = "provision-test-$label"
        $null = Register-ScheduledTask -TaskName $task -Action $action -User $user -Password $password -ErrorAction Stop
        try {
            Start-ScheduledTask -TaskName $task -ErrorAction Stop
            for ($i = 0; $i -lt 180 -and -not (Test-Path -LiteralPath "$directory\$label.code"); $i++) { Start-Sleep -Seconds 1 }
        } finally {
            Unregister-ScheduledTask -TaskName $task -Confirm:$false
        }
        if (-not (Test-Path -LiteralPath "$directory\$label.code")) { throw "以一般使用者執行 $name 沒有完成" }
        $output = [IO.File]::ReadAllText("$directory\$label.txt", [Text.Encoding]::UTF8)
        $code = [IO.File]::ReadAllText("$directory\$label.code").Trim()
        if ($code -cne '1') { throw "以一般使用者執行 $name 的結束碼應該是 1，實際是 ${code}：`n$output" }
        Assert-Text $output '錯誤：需要以系統管理員或 SYSTEM 執行'
    }
} finally {
    Remove-LocalUser -Name $user
}
Assert-Unchanged
exit 0
