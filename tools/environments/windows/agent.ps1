# 實測 VM 內的代理程式：開機時以 SYSTEM 啟動，由 COM1 逐個處理維護者機器的請求。
# 對應的另一端是 tools/environments/windows_vm.py，兩端的協定 MUST 一致：
#
#   訊框是一行 ASCII，前後都有換行：<標記><編號> <內容長度> <SHA-256> <內容的 base64>
#   請求的標記是 '#PVQ1 '，回應是 '#PVR1 '；編號是 32 個十六進位字元，回應使用請求的編號。
#   SHA-256 的輸入是「編號、一個換行、內容」。不完整或不符的訊框直接丟棄，由對方以相同的編號重送，
#   所以每一種請求 MUST 可以重複執行。
#   請求的內容是 JSON；回應的內容經 gzip 壓縮，解開後第一行是 JSON，其餘是位元組資料。
#   閒置時定期送出編號全為 0 的回應。對方收到它之前不送資料：開機途中的資料可能被當成序列滑鼠。
#
# 請求的 op：
#   ping                         boot（這次開機的識別，含開機時間）、stage（光碟的根目錄）、network
#   start key via job script     準備並啟動一次執行；ready 為 false 表示桌面還沒有登入。via 為 ssh 時只準備
#   poll key                     state：unknown、waiting、running、done 或 vanished；後兩者有 length 與 sha256
#   read key offset count        輸出的一段
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$ProgressPreference = 'SilentlyContinue'

$Root = 'C:\provision-agent'
$StageLabel = 'PROVISION'
$RequestMark = '#PVQ1 '
$ResponseMark = '#PVR1 '
$HelloId = '0' * 32
$IdleMilliseconds = 5000
$LineLimit = 4194304
$TaskName = 'provision-agent-desktop'
$PowerShell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$Utf8 = New-Object System.Text.UTF8Encoding $false

# ---- 訊框 ----

function ConvertTo-Hex {
    param([byte[]]$Bytes)
    return [BitConverter]::ToString($Bytes).Replace('-', '').ToLowerInvariant()
}

function Get-FrameHash {
    param([string]$Id, [byte[]]$Payload)
    $bytes = [byte[]]::new($Id.Length + 1 + $Payload.Length)
    [Text.Encoding]::ASCII.GetBytes("$Id`n").CopyTo($bytes, 0)
    $Payload.CopyTo($bytes, $Id.Length + 1)
    $sha = [Security.Cryptography.SHA256CryptoServiceProvider]::new()
    try {
        return ConvertTo-Hex ($sha.ComputeHash($bytes))
    } finally {
        $sha.Dispose()
    }
}

function Send-Response {
    param([IO.Ports.SerialPort]$Port, [string]$Id, [hashtable]$Reply)
    [byte[]]$body = @()
    if ($Reply.ContainsKey('body')) {
        $body = $Reply['body']
        $Reply.Remove('body')
    }
    $head = $Utf8.GetBytes((ConvertTo-Json -InputObject $Reply -Compress) + "`n")
    $memory = [IO.MemoryStream]::new()
    $gzip = [IO.Compression.GZipStream]::new($memory, [IO.Compression.CompressionMode]::Compress, $true)
    try {
        $gzip.Write($head, 0, $head.Length)
        if ($body.Length -gt 0) { $gzip.Write($body, 0, $body.Length) }
    } finally {
        $gzip.Dispose()
    }
    [byte[]]$payload = $memory.ToArray()
    $line = $ResponseMark + $Id + ' ' + $payload.Length + ' ' + (Get-FrameHash $Id $payload) + ' ' +
        [Convert]::ToBase64String($payload)
    $bytes = [Text.Encoding]::ASCII.GetBytes("`n$line`n")
    # 分次寫入，每次各自計算逾時
    for ($offset = 0; $offset -lt $bytes.Length; $offset += 4096) {
        $Port.Write($bytes, $offset, [Math]::Min(4096, $bytes.Length - $offset))
    }
}

# ---- 系統狀態 ----

# 存在揮發性的登錄機碼：重開機後消失，代理程式重新啟動或調整時鐘都不會改變它
function Get-BootId {
    $machine = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::LocalMachine, [Microsoft.Win32.RegistryView]::Registry64)
    $key = $machine.CreateSubKey('SOFTWARE\provision-agent',
        [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [Microsoft.Win32.RegistryOptions]::Volatile)
    try {
        $boot = [string]$key.GetValue('Boot')
        if (-not $boot) {
            $uptime = [Diagnostics.Stopwatch]::GetTimestamp() / [Diagnostics.Stopwatch]::Frequency
            $time = [DateTime]::UtcNow.AddSeconds(-$uptime).ToString('yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture)
            $boot = $time + '-' + [Guid]::NewGuid().ToString('N')
            $key.SetValue('Boot', $boot)
        }
        return $boot
    } finally {
        $key.Dispose()
        $machine.Dispose()
    }
}

function Get-StageRoot {
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if ($drive.DriveType -eq [IO.DriveType]::CDRom -and $drive.IsReady -and $drive.VolumeLabel -eq $StageLabel) {
            return $drive.Name
        }
    }
    return ''
}

function Test-Network {
    foreach ($adapter in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($adapter.OperationalStatus -ne [Net.NetworkInformation.OperationalStatus]::Up) { continue }
        if (@($adapter.GetIPProperties().GatewayAddresses).Count -gt 0) { return $true }
    }
    return $false
}

# 主控台上已登入且桌面已啟動的使用者
function Get-DesktopUser {
    $user = [string](Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).UserName
    if (-not $user -or [Diagnostics.Process]::GetProcessesByName('explorer').Length -eq 0) { return '' }
    return $user
}

# ---- 執行 ----

function Get-RunDirectory {
    param([string]$Key)
    if ($Key -cnotmatch '\A[0-9a-f]{32}\z') { throw 'key 的格式不正確' }
    return "$Root\runs\$Key"
}

function Start-Run {
    param([object]$Request)
    $directory = Get-RunDirectory $Request.key
    if ([IO.File]::Exists("$directory\started")) { return @{ ok = $true; ready = $true } }
    $user = ''
    if ($Request.via -ceq 'desktop') {
        $user = Get-DesktopUser
        if (-not $user) { return @{ ok = $true; ready = $false } }
    } elseif (@('serial', 'ssh') -cnotcontains $Request.via) {
        throw '不認得的 via'
    }
    [void][IO.Directory]::CreateDirectory($directory)
    [IO.File]::WriteAllText("$directory\job.json", $Request.job, $Utf8)
    if ($Request.script) {
        [IO.File]::WriteAllText("$directory\script.ps1", $Request.script, (New-Object System.Text.UTF8Encoding $true))
    }
    # 先留下標記再啟動，重送的請求才不會執行第二次
    [IO.File]::WriteAllText("$directory\started", $script:BootId, $Utf8)

    $arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Root\runner.ps1 $directory"
    if ($Request.via -ceq 'desktop') {
        $action = New-ScheduledTaskAction -Execute $PowerShell -Argument "-WindowStyle Hidden $arguments"
        $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances Parallel -Priority 4
        $null = Register-ScheduledTask -TaskName $TaskName -Action $action -Principal $principal -Settings $settings `
            -Force -ErrorAction Stop
        Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    } elseif ($Request.via -ceq 'serial') {
        $info = [Diagnostics.ProcessStartInfo]::new($PowerShell, $arguments)
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $process = [Diagnostics.Process]::Start($info)
        $process.StandardInput.Close()
        $process.Dispose()
    }
    return @{ ok = $true; ready = $true }
}

# 合併成一個檔案：先 stdout，後 stderr
function Join-Output {
    param([string]$Directory)
    if ([IO.File]::Exists("$Directory\output")) { return }
    $target = [IO.File]::Create("$Directory\output.part")
    try {
        foreach ($name in 'stdout', 'stderr') {
            if (-not [IO.File]::Exists("$Directory\$name")) { continue }
            $source = [IO.FileStream]::new("$Directory\$name", [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try { $source.CopyTo($target) } finally { $source.Dispose() }
        }
    } finally {
        $target.Dispose()
    }
    [IO.File]::Move("$Directory\output.part", "$Directory\output")
}

function Get-RunState {
    param([object]$Request)
    $directory = Get-RunDirectory $Request.key
    if (-not [IO.File]::Exists("$directory\started")) { return @{ ok = $true; state = 'unknown' } }
    $state = 'waiting'
    if ([IO.File]::ReadAllText("$directory\started") -cne $script:BootId) {
        $state = 'vanished'
    } elseif ([IO.File]::Exists("$directory\pid")) {
        $id = [int][IO.File]::ReadAllText("$directory\pid")
        $state = if ($null -ne (Get-Process -Id $id -ErrorAction SilentlyContinue)) { 'running' } else { 'vanished' }
    }
    # 最後才看結束碼：可能剛好在上面的檢查期間結束
    $code = 0
    if ([IO.File]::Exists("$directory\code")) {
        $state = 'done'
        $code = [int][IO.File]::ReadAllText("$directory\code")
    }
    if (@('done', 'vanished') -cnotcontains $state) { return @{ ok = $true; state = $state } }

    Join-Output $directory
    $sha = [Security.Cryptography.SHA256CryptoServiceProvider]::new()
    $stream = [IO.File]::OpenRead("$directory\output")
    try {
        $hash = ConvertTo-Hex ($sha.ComputeHash($stream))
        $length = $stream.Length
    } finally {
        $stream.Dispose()
        $sha.Dispose()
    }
    return @{ ok = $true; state = $state; code = $code; length = $length; sha256 = $hash }
}

function Read-Run {
    param([object]$Request)
    $directory = Get-RunDirectory $Request.key
    $stream = [IO.File]::OpenRead("$directory\output")
    try {
        $count = [int][Math]::Min([long]$Request.count, $stream.Length - [long]$Request.offset)
        if ($count -le 0) { throw 'offset 超過輸出的長度' }
        [void]$stream.Seek([long]$Request.offset, [IO.SeekOrigin]::Begin)
        $bytes = [byte[]]::new($count)
        $done = 0
        while ($done -lt $count) {
            $read = $stream.Read($bytes, $done, $count - $done)
            if ($read -eq 0) { throw '輸出不完整' }
            $done += $read
        }
    } finally {
        $stream.Dispose()
    }
    return @{ ok = $true; body = $bytes }
}

function Invoke-Request {
    param([object]$Request)
    if ($Request.op -ceq 'ping') {
        return @{ ok = $true; boot = $script:BootId; stage = Get-StageRoot; network = Test-Network }
    }
    if ($Request.op -ceq 'start') { return Start-Run $Request }
    if ($Request.op -ceq 'poll') { return Get-RunState $Request }
    if ($Request.op -ceq 'read') { return Read-Run $Request }
    throw '不認得的 op'
}

function Invoke-Line {
    param([IO.Ports.SerialPort]$Port, [string]$Line)
    # 標記之前可能有雜訊
    $start = $Line.LastIndexOf($RequestMark, [StringComparison]::Ordinal)
    if ($start -lt 0) { return }
    $frame = $Line.Substring($start + $RequestMark.Length)
    if ($frame -cnotmatch '\A([0-9a-f]{32}) ([0-9]{1,9}) ([0-9a-f]{64}) ([A-Za-z0-9+/]*={0,2})\r?\z') { return }
    $id, $length, $hash, $text = $Matches[1], $Matches[2], $Matches[3], $Matches[4]
    try {
        [byte[]]$payload = [Convert]::FromBase64String($text)
    } catch {
        return
    }
    if ($payload.Length -ne [int]$length -or (Get-FrameHash $id $payload) -cne $hash) { return }
    try {
        $reply = Invoke-Request (ConvertFrom-Json -InputObject $Utf8.GetString($payload))
    } catch {
        $reply = @{ ok = $false; error = $_.Exception.Message }
    }
    Send-Response $Port $id $reply
}

function Invoke-Port {
    param([IO.Ports.SerialPort]$Port)
    $pending = [Text.StringBuilder]::new()
    $buffer = [byte[]]::new(65536)
    $newline = [char]10
    Send-Response $Port $HelloId @{ ok = $true; boot = $script:BootId }
    while ($true) {
        try {
            $count = $Port.Read($buffer, 0, $buffer.Length)
        } catch {
            if ($_.Exception.GetBaseException() -isnot [TimeoutException]) { throw }
            Send-Response $Port $HelloId @{ ok = $true; boot = $script:BootId }
            continue
        }
        [void]$pending.Append([Text.Encoding]::ASCII.GetString($buffer, 0, $count))
        $text = $pending.ToString()
        $end = $text.LastIndexOf($newline)
        if ($end -lt 0) {
            if ($pending.Length -gt $LineLimit) { [void]$pending.Clear() }
            continue
        }
        [void]$pending.Clear()
        [void]$pending.Append($text.Substring($end + 1))
        foreach ($line in $text.Substring(0, $end).Split($newline)) { Invoke-Line $Port $line }
    }
}

$BootId = Get-BootId
while ($true) {
    $port = $null
    try {
        $port = [IO.Ports.SerialPort]::new('COM1', 115200, [IO.Ports.Parity]::None, 8, [IO.Ports.StopBits]::One)
        $port.ReadBufferSize = 65536
        $port.WriteBufferSize = 65536
        $port.ReadTimeout = $IdleMilliseconds
        $port.WriteTimeout = 60000
        $port.DtrEnable = $true
        $port.RtsEnable = $true
        $port.Open()
        Invoke-Port $port
    } catch {
        # 重新開啟序列埠；沒有其他管道可以回報
        Start-Sleep -Seconds 2
    } finally {
        if ($null -ne $port) { $port.Dispose() }
    }
}
