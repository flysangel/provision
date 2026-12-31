# 本專案安裝後，使用者自行換成別的版本：再套用時略過，還原時保留它（FR-017）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$stage = Split-Path $PSScriptRoot
$script = Join-Path $stage '7zip.ps1'
$verify = Join-Path $stage '7zip.verify.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$stateKey = 'HKLM:\SOFTWARE\provision\7zip'
$work = Join-Path ([IO.Path]::GetTempPath()) ('7zip-case-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $work

function Get-State {
    $lines = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $verify)
    if ($LASTEXITCODE -ne 0) { throw '無法讀回狀態' }
    return $lines -join "`n"
}

# 執行受測腳本；以結果檔判斷，不受主控台編碼影響
function Invoke-Target {
    param([string]$Path, [string]$Action, [string]$Expected)
    $file = Join-Path $work 'result.json'
    if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    $env:PROVISION_RESULT_FILE = $file
    & $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Path $Action | Out-Host
    $code = $LASTEXITCODE
    $env:PROVISION_RESULT_FILE = $null
    if (-not (Test-Path -LiteralPath $file)) { throw "$Action 沒有結果，結束碼是 $code" }
    $result = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
    $wanted = if ($Expected -eq '失敗') { 1 } else { 0 }
    if ($result.result -cne $Expected -or $code -ne $wanted) {
        throw "$Action 應該是${Expected}，實際是 $($result.result)（$($result.reason)），結束碼是 $code"
    }
}

function Invoke-Installer {
    param([string]$Arguments)
    $process = Start-Process -FilePath 'msiexec.exe' -ArgumentList "$Arguments /qn /norestart" -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "msiexec $Arguments 失敗，結束碼是 $($process.ExitCode)" }
}

$package = Join-Path $work '7z2501-x64.msi'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$url = 'https://github.com/ip7z/7zip/releases/download/25.01/7z2501-x64.msi'
(New-Object Net.WebClient).DownloadFile($url, $package)
$hash = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash
if ($hash -ne 'e7eb0b7ed5efa4e087b7b17f191797f7af5b7f442d1290c66f3a21777005ef57') { throw '25.01 的校驗碼不符' }

Invoke-Target $script 'apply' '成功'
$codes = @((Get-ItemProperty -LiteralPath $stateKey).Installed)
if ($codes.Count -ne 1) { throw "應該記下一個產品代碼，實際是 $($codes -join ' ')" }
Invoke-Installer "/x $($codes[0])"
Invoke-Installer "/i `"$package`""

$before = Get-State
if ($before -notmatch 'file\.version=25\.01') { throw "沒有換成 25.01：`n$before" }
Invoke-Target $script 'apply' '略過'
if ((Get-State) -cne $before) { throw '略過套用後狀態應該不變' }
Invoke-Target $script 'restore' '成功'
if ((Get-State) -cne $before) { throw '還原時應該保留使用者安裝的版本' }
Invoke-Target $script 'restore' '略過'
if ((Get-State) -cne $before) { throw '略過還原後狀態應該不變' }
exit 0
