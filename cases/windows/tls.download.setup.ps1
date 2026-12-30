# 下載失敗與校驗碼不符：套用以 1 結束、說明原因，設定不變，也沒有留下套用過的狀態
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$stage = Split-Path -Parent $PSScriptRoot
$verify = Join-Path $stage 'tls.verify.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$work = Join-Path ([IO.Path]::GetTempPath()) ('provision-case-' + [Guid]::NewGuid().ToString('N'))

function Get-State {
    $lines = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $verify)
    if ($LASTEXITCODE -ne 0 -or $lines.Count -eq 0) { throw '無法讀回狀態' }
    return $lines -join "`n"
}

function Invoke-Tls {
    param([string]$Directory, [string]$Action)
    $output = Join-Path $Directory 'stdout.txt'
    $errors = Join-Path $Directory 'stderr.txt'
    $arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Directory\tls.ps1`" $Action"
    $process = Start-Process -FilePath $powershell -ArgumentList $arguments -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $output -RedirectStandardError $errors
    # 保留控制代碼，結束後才讀得到 ExitCode
    $null = $process.Handle
    $process.WaitForExit()
    return [pscustomobject]@{
        ExitCode = $process.ExitCode
        Output   = [IO.File]::ReadAllText($output, [Text.Encoding]::UTF8)
        Error    = [IO.File]::ReadAllText($errors, [Text.Encoding]::UTF8)
    }
}

function Assert-Untouched {
    param([string]$Before, [string]$Label)
    $after = Get-State
    if ($after -cne $Before) { throw "${Label}：狀態與套用前不同`n$after" }
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\provision\tls') { throw "${Label}：留下了登錄狀態" }
    $record = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'provision\state\tls.json'
    foreach ($path in $record, "$record.pending") {
        if (Test-Path -LiteralPath $path) { throw "${Label}：留下了 $path" }
    }
}

$source = [IO.File]::ReadAllText((Join-Path $stage 'tls.ps1'), [Text.Encoding]::UTF8)
$scenarios = @(
    # 本機的 9 埠沒有服務，連線會立即失敗
    @{
        Name = 'unreachable'; Expected = '下載失敗'
        Old = 'https://www.nartac.com/Downloads/IISCrypto/IISCryptoCli.exe'; New = 'http://127.0.0.1:9/IISCryptoCli.exe'
    }
    @{
        Name = 'mismatch'; Expected = '校驗碼不符'
        Old = '013cc959714f52edd087ee8976abf2f645d354a8e76055b0040913a80889b39c'; New = '0' * 64
    }
)
$before = Get-State
$savedRunDirectory = $env:PROVISION_RUN_DIR
try {
    foreach ($scenario in $scenarios) {
        $name = $scenario.Name
        $count = [regex]::Matches($source, [regex]::Escape($scenario.Old)).Count
        if ($count -ne 1) { throw "${name}：tls.ps1 中要替換的內容有 $count 處，應該是 1 處" }

        # 同一目錄有 VERSION 與 SHA256SUMS，且 PROVISION_RUN_DIR 指向它時，腳本不比對自己的內容
        $directory = Join-Path $work $name
        $null = [IO.Directory]::CreateDirectory($directory)
        $utf8 = New-Object System.Text.UTF8Encoding $false
        [IO.File]::WriteAllText("$directory\tls.ps1", $source.Replace($scenario.Old, $scenario.New), (New-Object System.Text.UTF8Encoding $true))
        [IO.File]::WriteAllText("$directory\VERSION", "0.0.0`n指定`n", $utf8)
        [IO.File]::WriteAllText("$directory\SHA256SUMS", '', $utf8)
        $env:PROVISION_RUN_DIR = $directory

        $result = Invoke-Tls $directory 'apply'
        if ($result.ExitCode -ne 1) { throw "${name}：結束碼應該是 1，實際是 $($result.ExitCode)：$($result.Error)" }
        if (-not $result.Error.Contains($scenario.Expected)) { throw "${name}：錯誤沒有說明「$($scenario.Expected)」：$($result.Error)" }
        Assert-Untouched $before "$name 套用"

        $result = Invoke-Tls $directory 'restore'
        if ($result.ExitCode -ne 0 -or -not $result.Output.Contains('略過')) {
            throw "${name}：還原應該略過，結束碼 $($result.ExitCode)：$($result.Output)$($result.Error)"
        }
        Assert-Untouched $before "$name 還原"
    }
} finally {
    $env:PROVISION_RUN_DIR = $savedRunDirectory
    if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work, $true) }
}
exit 0
