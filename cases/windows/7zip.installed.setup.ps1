# 原本就有別的來源的 7-Zip：套用與還原都略過，版本不變，也不建立狀態（US1-9、US2-3）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$stage = Split-Path $PSScriptRoot
$script = Join-Path $stage '7zip.ps1'
$verify = Join-Path $stage '7zip.verify.ps1'
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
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

function Install-OtherVersion {
    $package = Join-Path $work '7z2501-x64.msi'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $url = 'https://github.com/ip7z/7zip/releases/download/25.01/7z2501-x64.msi'
    (New-Object Net.WebClient).DownloadFile($url, $package)
    $hash = (Get-FileHash -LiteralPath $package -Algorithm SHA256).Hash
    if ($hash -ne 'e7eb0b7ed5efa4e087b7b17f191797f7af5b7f442d1290c66f3a21777005ef57') { throw '25.01 的校驗碼不符' }
    $process = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$package`" /qn /norestart" -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "無法安裝 25.01，結束碼是 $($process.ExitCode)" }
}

Install-OtherVersion
$before = Get-State
if ($before -notmatch 'file\.version=25\.01') { throw "前置的 25.01 沒有裝好：`n$before" }
foreach ($action in 'restore', 'apply', 'apply', 'restore') {
    Invoke-Target $script $action '略過'
    $after = Get-State
    if ($after -cne $before) { throw "$action 之後的狀態改變：`n$after" }
}
if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\provision\7zip') { throw '略過時不應該建立狀態' }
exit 0
