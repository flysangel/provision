# 執行 agent.ps1 準備好的一次執行。serial、desktop 與 ssh 都由它啟動受測腳本，環境變數與結果的取得方式才會相同。
# 目錄內的檔案：job.json（program、arguments、environment）、pid、stdout、stderr、code；code 最後才出現
param([string]$Directory = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$utf8 = New-Object System.Text.UTF8Encoding $false

# 依 Windows 命令列的規則加上引號；與 windows/lib/common.ps1 相同
function ConvertTo-Argument {
    param([string]$Text)
    if ($Text -ne '' -and $Text -notmatch '[\s"]') { return $Text }
    return '"' + (($Text -replace '(\\*)"', '$1$1\"') -replace '(\\+)\z', '$1$1') + '"'
}

# 改名後才算寫完
function Write-Complete {
    param([string]$Name, [string]$Text)
    [IO.File]::WriteAllText("$Directory\$Name.part", $Text, $utf8)
    [IO.File]::Move("$Directory\$Name.part", "$Directory\$Name")
}

Write-Complete 'pid' ([string]$PID)
$job = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText("$Directory\job.json", $utf8))
# 子行程共用這個主控台，PowerShell 自己的錯誤訊息才會是 UTF-8；沒有主控台時不能設定，不影響受測腳本的輸出
try { [Console]::OutputEncoding = $utf8 } catch { $null = $_ }

$info = [Diagnostics.ProcessStartInfo]::new()
$info.FileName = $job.program
$info.Arguments = @(@($job.arguments) | ForEach-Object { ConvertTo-Argument $_ }) -join ' '
$info.UseShellExecute = $false
$info.WorkingDirectory = "$env:SystemDrive\"
$info.RedirectStandardInput = $true
$info.RedirectStandardOutput = $true
$info.RedirectStandardError = $true
foreach ($property in $job.environment.PSObject.Properties) {
    $info.EnvironmentVariables[$property.Name] = [string]$property.Value
}

$files = @('stdout', 'stderr' | ForEach-Object {
        [IO.FileStream]::new("$Directory\$_", [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
    })
$process = [Diagnostics.Process]::Start($info)
try {
    $process.StandardInput.Close()
    # 直接複製位元組，不經過編碼轉換
    $copies = [Threading.Tasks.Task[]]@(
        $process.StandardOutput.BaseStream.CopyToAsync($files[0])
        $process.StandardError.BaseStream.CopyToAsync($files[1])
    )
    $process.WaitForExit()
    # 留在背景的子行程可能不關閉輸出，不無限期等待
    [void][Threading.Tasks.Task]::WaitAll($copies, 10000)
    $code = $process.ExitCode
} finally {
    foreach ($file in $files) { $file.Dispose() }
    $process.Dispose()
}
Write-Complete 'code' ([string]$code)
exit $code
