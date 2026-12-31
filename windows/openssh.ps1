# provision:summary 安裝 OpenSSH 並開放 22 埠
# provision:reboot yes
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision 的 Windows 共用函式。原稿是 windows/lib/common.ps1，由 tools embed 寫入每支腳本；不要在各腳本內修改。
# 只支援 Windows PowerShell 5.1。這裡只定義函式與常數，載入時不輸出、不連線、不改動系統。
#
# == 設定項目的用法 ==
# 共用區段之後呼叫一次 Invoke-ProvisionItem；它會結束腳本，後面的程式不會執行。完整的例子：
#
#   $Key = 'HKLM\SOFTWARE\Policies\Example'
#   Invoke-ProvisionItem -Name 'example' -Action $Action -Version $Version `
#       -ReadOriginal { @{ enabled = Get-ProvisionRegistryValue $script:Key 'Enabled' } } `
#       -TestApplied {
#           $now = Get-ProvisionRegistryValue $script:Key 'Enabled'
#           if (-not $now.exists -or $now.kind -ne 'DWord' -or $now.data -ne '0') { 'Enabled 不是 0' }
#       } `
#       -Apply { Set-ProvisionRegistryValue $script:Key 'Enabled' 'DWord' 0 } `
#       -Restore { param($original) Restore-ProvisionRegistryValue $original.enabled } `
#       -TestRestored {
#           param($original)
#           if (-not (Test-ProvisionRegistryValue $original.enabled)) { 'Enabled 與原值不同' }
#       } `
#       -GetDefault {
#           param($platform)
#           if ($platform -eq 'windows-server-2025') { @{ enabled = New-ProvisionRegistrySnapshot $script:Key 'Enabled' } }
#       } `
#       -RebootMessage '範例設定'
#
# scriptblock 內讀取腳本層的變數時 MUST 寫成 $script:<名稱>；只寫 $<名稱> 可能取到流程函式的同名變數（例如 $file、$state）。
# 這裡的函式只能在 Invoke-ProvisionItem 的 scriptblock 或 Invoke-ProvisionMain 內呼叫，由它們準備錯誤處理與暫存目錄。
#
# 必填的 scriptblock：
#   ReadOriginal  {}                         回傳一個 hashtable 或物件：原值。只能含字串、布林、整數、陣列、hashtable 與物件。
#   TestApplied   {}                         讀回目前狀態；每個未達成的地方輸出一個字串，都達成時不輸出。
#   Apply         {param($original, $prepared)}   改動。記錄無效時 $original 是 $null。
#   Restore       {param($original, $isDefault)}  設回 $original；MUST 可重複執行。$isDefault 表示用的是預設值。
#   TestRestored  {param($original, $isDefault)}  讀回；每個不符的地方輸出一個字串。
# 選填：
#   GetDefault    {param($platform)}  記錄遺失時使用，回傳與 ReadOriginal 相同格式的預設值。
#                 沒有提供或沒有輸出表示該系統尚未量測：還原在改動前以失敗停止。
#   SkipApply     {}  套用前先執行；輸出一個字串（原因）就略過，而且不建立狀態。
#   Prepare       {}  有未達成的地方時，在建立狀態與改動之前執行，例如下載；失敗時系統與狀態都不變。輸出傳給 Apply 的 $prepared。
#   RestoreRunner {param($run)}  把還原交給其他行程，見下。
#   RebootMessage 字串；有實際改動時印出「需要重開機後才會生效：<內容>」。
# $original 一律是經過 JSON 往返的物件，第一次套用時也相同。
# scriptblock 內以 Stop-Provision <結束碼> <訊息> 停止；其他例外的結束碼是 1。Apply、Restore 的一般輸出會被丟棄，
# 要給使用者看的訊息用 Write-ProvisionLine。模組的 cmdlet 不一定沿用 $ErrorActionPreference，要自行加上 -ErrorAction Stop。
#
# 由本專案安裝的軟體：安裝後立即 Set-ProvisionInstalled (@(Get-ProvisionInstalled) + '<代碼>')。
# 還原時只移除 @(Get-ProvisionInstalled) 列出的，不論 $original 或預設值的內容；移除後不需清空，還原成功時會清空。
#
# 交給其他行程還原（openssh）：「略過」由前景判斷。需要還原時呼叫 RestoreRunner，它以
#   $job = New-ProvisionRestoreJob $run
# 準備受保護的目錄，再以 $job.Execute 與 $job.Arguments 建立 SYSTEM 排程工作，等待 $job.ResultFile 出現，
# 最後輸出 Read-ProvisionResult $job.ResultFile。該行程執行同一支腳本與同一套狀態函式。工作結束後由 RestoreRunner 刪除 $job.Directory。
#
# == provision.ps1 與 menu.ps1 的用法 ==
#   Invoke-ProvisionMain {
#       $run = Initialize-ProvisionRun -Name 'provision' -Version $Version -Arguments @('apply', '-Only', $only)
#       $flags = Get-ProvisionFile $run 'flags.json'
#       $code = Invoke-ProvisionScript -Path (Get-ProvisionFile $run 'power.ps1') -Arguments @('apply') `
#           -Environment @{ PROVISION_RUN_DIR = $run.Directory; PROVISION_RESULT_FILE = $file }
#       $result = Read-ProvisionResult $file      # 沒有結果檔或內容不正確時是 $null
#       if ($code -ne 0) { Stop-Provision 1 }     # 沒有訊息時只設定結束碼，不印「錯誤」
#   }
# Initialize-ProvisionRun 做完版本決定與自我比對；內容與該版不同時改執行該版並結束。
#   -Arguments          交給該版的參數，不含 -Version。
#   -AllowStandardUser  不要求系統管理員（選單）。
#   -ForDownload        在整包內仍重新取得該版的檔案（provision.ps1 download）。
#   回傳 Name、Version、Source（指定或自動選）、Directory（含 VERSION 與 SHA256SUMS）、Platform、Package（是否在整包內）。
# Get-ProvisionFile <run> <檔名>   回傳該版檔案的路徑；目錄內已有就直接使用，沒有就下載並比對。
# Get-ProvisionFileList <run>      輸出該版 SHA256SUMS 中 windows/ 的檔案，每個有 Name 與 Hash。整包自己的清單沒有 windows/，結果是空的。
# Get-ProvisionTemp                這趟的暫存目錄；結束時刪除，只允許 SYSTEM 與 Administrators（一般使用者執行時加上自己）。
#
# == 其他函式 ==
# Write-ProvisionLine <文字>、Write-ProvisionWarning <文字>   寫到 stdout；重新導向時是 UTF-8。
# Get-ProvisionDownload -Url -Sha256 -Name   下載外部檔案並比對固定的 SHA-256，回傳路徑；失敗或不符時以 1 停止。
# Invoke-ProvisionCommand -File -Arguments [-SuccessCodes 0,3010] [-IgnoreExitCode] [-TimeoutSeconds]
#   執行外部命令，回傳 ExitCode、Output、Error。只寫檔名時使用 System32 內的程式。
# Invoke-ProvisionScript -Path -Arguments -Environment   以獨立的 powershell.exe 執行，輸出直接顯示，回傳結束碼。
# 登錄路徑寫成 'HKLM\...'，一律使用 64 位元的檢視：
#   Get-ProvisionRegistryValue <路徑> <名稱>       快照：path、name、exists、kind、data、missing_from
#     data：DWord、QWord 是十進位字串；Binary、None 是 base64；MultiString 是字串陣列；ExpandString 不展開。
#   New-ProvisionRegistrySnapshot <路徑> <名稱> [<型別> <data>] [-MissingFrom <路徑>]   自行組出快照，給預設值使用
#   Set-ProvisionRegistryValue <路徑> <名稱> <型別> <data>、Remove-ProvisionRegistryValue <路徑> <名稱>
#   Restore-ProvisionRegistryValue <快照>、Test-ProvisionRegistryValue <快照>（目前與快照相同時為 $true）
#   Get-ProvisionRegistryTree <路徑>、Restore-ProvisionRegistryTree <快照>、Test-ProvisionRegistryTree <快照>   整個子樹
#
# == 環境變數 ==
# PROVISION_RUN_DIR         啟動方已決定版本的目錄；只有腳本就在該目錄內時才有效。
# PROVISION_RESULT_FILE     結束時寫入 {"result": "成功|略過|失敗", "reason": "..."}，UTF-8。
# PROVISION_DIRECT_RESTORE  '1' 表示這個行程就是 RestoreRunner 啟動的，直接還原。
# PROVISION_VERSION、PROVISION_RELEASE_URL、PROVISION_RAW_URL   見 contracts/scripts.md。

# 測試以文字替換下面三行的值。狀態目錄的上一層也會設定權限，替換時要使用專用的兩層目錄，例如 <暫存>\provision\state
$ProvisionStateDirectory = '%ProgramData%\provision\state'
$ProvisionStateKey = 'HKLM\SOFTWARE\provision'
$ProvisionSystemKey = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion'

# 支援的系統；與 tools/windows-platforms.json 一致
$ProvisionPlatforms = @(
    @{ Id = 'windows-server-2022'; Build = 20348; Type = 'Server'; Editions = @('ServerStandard', 'ServerDatacenter', 'ServerStandardEval', 'ServerDatacenterEval') }
    @{ Id = 'windows-server-2025'; Build = 26100; Type = 'Server'; Editions = @('ServerStandard', 'ServerDatacenter', 'ServerStandardEval', 'ServerDatacenterEval') }
    @{ Id = 'windows-10-22h2'; Build = 19045; Type = 'Client'; Editions = @('Professional', 'Enterprise', 'Education', 'EnterpriseEval') }
    @{ Id = 'windows-11-24h2'; Build = 26100; Type = 'Client'; Editions = @('Professional', 'Enterprise', 'Education', 'EnterpriseEval') }
)

$ProvisionVersionPattern = '(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)'
# HKCU 只供測試替換
$ProvisionHives = @{ HKLM = 'LocalMachine'; HKCU = 'CurrentUser' }
# 依序是 SYSTEM 與 Administrators
$ProvisionTrustedSids = @('S-1-5-18', 'S-1-5-32-544')
$ProvisionUtf8 = New-Object System.Text.UTF8Encoding $false
# 遇到無法轉換的內容時丟出例外，不悄悄換成別的字元
$ProvisionUtf8Strict = New-Object System.Text.UTF8Encoding $false, $true

# ---- 輸出、錯誤與結束 ----

function Write-ProvisionText {
    param([string]$Text, [switch]$ToError)
    $redirected = if ($ToError) { [Console]::IsErrorRedirected } else { [Console]::IsOutputRedirected }
    if (-not $redirected) {
        if ($ToError) { [Console]::Error.WriteLine($Text) } else { [Console]::Out.WriteLine($Text) }
        return
    }
    # 沒有主控台時不能設定 OutputEncoding，所以直接寫入 UTF-8 的位元組
    $bytes = $ProvisionUtf8.GetBytes($Text + [Environment]::NewLine)
    $stream = if ($ToError) { [Console]::OpenStandardError() } else { [Console]::OpenStandardOutput() }
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Flush()
}

function Write-ProvisionLine {
    param([string]$Text)
    Write-ProvisionText $Text
}

function Write-ProvisionWarning {
    param([string]$Text)
    Write-ProvisionText "警告：$Text"
}

# 以指定的結束碼停止；沒有訊息時不印出錯誤
function Stop-Provision {
    param([int]$Code, [string]$Message = '')
    $exception = [Exception]::new($Message)
    $exception.Data['ProvisionExitCode'] = $Code
    throw $exception
}

function Get-ProvisionExitCode {
    param([Exception]$Exception)
    while ($null -ne $Exception) {
        if ($Exception.Data.Contains('ProvisionExitCode')) { return [int]$Exception.Data['ProvisionExitCode'] }
        $Exception = $Exception.InnerException
    }
    return 1
}

# 一行的錯誤訊息；.NET 方法的例外取內層，去掉「呼叫 X 時發生例外」
function Get-ProvisionErrorText {
    param([Exception]$Exception)
    while ($Exception -is [Management.Automation.MethodInvocationException] -and $null -ne $Exception.InnerException) {
        $Exception = $Exception.InnerException
    }
    return ($Exception.Message -replace '\s+', ' ').Trim()
}

# 執行整個流程並結束腳本：處理輸出編碼、錯誤、結果檔與暫存目錄
function Invoke-ProvisionMain {
    param([scriptblock]$Body)
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $script:ProvisionContext = @{ Item = ''; Temp = ''; Delegated = $false; Result = ''; Reason = '' }
    $exitCode = 0
    $savedProtocol = [Net.ServicePointManager]::SecurityProtocol
    $savedEncoding = $null
    try {
        $savedEncoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = $ProvisionUtf8
    } catch {
        # 沒有主控台；重新導向時的輸出仍是 UTF-8
        $savedEncoding = $null
    }
    try {
        [Net.ServicePointManager]::SecurityProtocol = $savedProtocol -bor [Net.SecurityProtocolType]::Tls12
        $null = & $Body
    } catch {
        $exitCode = Get-ProvisionExitCode $_.Exception
        $message = Get-ProvisionErrorText $_.Exception
        if ($message) {
            Write-ProvisionText "錯誤：$message" -ToError
            $script:ProvisionContext.Result = '失敗'
            $script:ProvisionContext.Reason = $message
        }
    } finally {
        $temp = $script:ProvisionContext.Temp
        if ($temp -and [IO.Directory]::Exists($temp)) {
            try {
                [IO.Directory]::Delete($temp, $true)
            } catch {
                Write-ProvisionWarning "無法刪除暫存目錄 $temp"
            }
        }
        # 已交給該版執行時，由它寫結果檔
        if ($env:PROVISION_RESULT_FILE -and $script:ProvisionContext.Result -and -not $script:ProvisionContext.Delegated) {
            try {
                Write-ProvisionResult $env:PROVISION_RESULT_FILE $script:ProvisionContext.Result $script:ProvisionContext.Reason
            } catch {
                Write-ProvisionWarning '無法寫入結果檔'
            }
        }
        [Net.ServicePointManager]::SecurityProtocol = $savedProtocol
        if ($null -ne $savedEncoding) {
            try { [Console]::OutputEncoding = $savedEncoding } catch { $savedEncoding = $null }
        }
    }
    exit $exitCode
}

function Write-ProvisionResult {
    param([string]$Path, [string]$Result, [string]$Reason)
    $json = ConvertTo-ProvisionJson ([ordered]@{ result = $Result; reason = $Reason })
    # 等待的一方只會看到完整的檔案
    [IO.File]::WriteAllText("$Path.part", $json, $ProvisionUtf8)
    [IO.File]::Delete($Path)
    [IO.File]::Move("$Path.part", $Path)
}

function Read-ProvisionResult {
    param([string]$Path)
    if (-not [IO.File]::Exists($Path)) { return $null }
    try {
        $value = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path, $ProvisionUtf8Strict))
        if (@('成功', '略過', '失敗') -ccontains $value.result -and $value.reason -is [string]) { return $value }
    } catch {
        return $null
    }
    return $null
}

# ---- JSON 與雜湊 ----

# 重建成單純的內容。PowerShell 5.1 會把某些陣列輸出成 {"value": [...], "Count": n}，改用 ArrayList 可避免
function ConvertTo-ProvisionPlain {
    param([object]$Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [string] -or $Value -is [Enum]) { return [string]$Value }
    if ($Value -is [bool] -or $Value -is [int] -or $Value -is [long]) { return $Value }
    if ($Value -is [uint32]) { return [long]$Value }
    if ($Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        foreach ($key in $Value.Keys) { $result[[string]$key] = ConvertTo-ProvisionPlain $Value[$key] }
        return $result
    }
    if ($Value -is [Management.Automation.PSCustomObject]) {
        $result = [ordered]@{}
        foreach ($property in $Value.PSObject.Properties) {
            $result[$property.Name] = ConvertTo-ProvisionPlain $property.Value
        }
        return $result
    }
    if ($Value -is [Collections.IEnumerable]) {
        $list = [Collections.ArrayList]::new()
        foreach ($element in $Value) { [void]$list.Add((ConvertTo-ProvisionPlain $element)) }
        return , $list
    }
    throw "不能記錄的型別：$($Value.GetType().FullName)"
}

function ConvertTo-ProvisionJson {
    param([object]$Value)
    return ConvertTo-Json -InputObject (ConvertTo-ProvisionPlain $Value) -Depth 50 -Compress
}

function Get-ProvisionBytesHash {
    param([byte[]]$Bytes)
    $sha = [Security.Cryptography.SHA256CryptoServiceProvider]::new()
    try {
        return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-ProvisionFileHash {
    param([string]$Path)
    return Get-ProvisionBytesHash ([IO.File]::ReadAllBytes($Path))
}

# ---- 目錄的權限與暫存目錄 ----

function Test-ProvisionAdministrator {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# 只允許 SYSTEM 與 Administrators，不繼承上層；CurrentUser 另外允許目前的使用者
function New-ProvisionDirectorySecurity {
    param([switch]$CurrentUser)
    $security = [Security.AccessControl.DirectorySecurity]::new()
    $security.SetAccessRuleProtection($true, $false)
    $sids = $ProvisionTrustedSids
    if ($CurrentUser) {
        $sids += [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    } else {
        $security.SetOwner([Security.Principal.SecurityIdentifier]$ProvisionTrustedSids[1])
    }
    foreach ($sid in $sids) {
        $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                [Security.Principal.SecurityIdentifier]$sid, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
    }
    return $security
}

# 目錄存在時，必須是真正的目錄且擁有者可信；一般使用者可以在 ProgramData 先建立同名目錄
function Assert-ProvisionDirectory {
    param([string]$Path)
    if ([IO.File]::Exists($Path)) { Stop-Provision 1 "$Path 已存在但不是目錄" }
    if (-not [IO.Directory]::Exists($Path)) { return }
    $info = [IO.DirectoryInfo]::new($Path)
    if (($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        Stop-Provision 1 "$Path 是連結，不能使用；請檢查後刪除"
    }
    $acl = $info.GetAccessControl([Security.AccessControl.AccessControlSections]::Owner)
    $owner = $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($ProvisionTrustedSids -notcontains $owner) {
        Stop-Provision 1 "$Path 的擁有者不是 SYSTEM 或 Administrators，不能使用；請檢查後刪除"
    }
}

function Get-ProvisionTemp {
    if (-not $script:ProvisionContext.Temp) {
        $administrator = Test-ProvisionAdministrator
        # 使用者自己的暫存目錄可由未提升權限的程式更換內容，所以管理員使用 Windows 的
        $base = if ($administrator) {
            Join-Path ([Environment]::GetFolderPath('Windows')) 'Temp'
        } else {
            [IO.Path]::GetTempPath()
        }
        $path = Join-Path $base ('provision-' + [Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($path, (New-ProvisionDirectorySecurity -CurrentUser:(-not $administrator)))
        $script:ProvisionContext.Temp = $path
        if ($administrator) { Assert-ProvisionDirectory $path }
    }
    return $script:ProvisionContext.Temp
}

# ---- 外部命令 ----

# 依 Windows 命令列的規則加上引號
function ConvertTo-ProvisionArgument {
    param([string]$Text)
    if ($Text -ne '' -and $Text -notmatch '[\s"]') { return $Text }
    return '"' + (($Text -replace '(\\*)"', '$1$1\"') -replace '(\\+)\z', '$1$1') + '"'
}

function New-ProvisionStartInfo {
    param([string]$File, [string[]]$Arguments = @(), [hashtable]$Environment = @{})
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $File
    $info.Arguments = @($Arguments | ForEach-Object { ConvertTo-ProvisionArgument $_ }) -join ' '
    $info.UseShellExecute = $false
    # 啟動後立即關閉，命令不會等待輸入
    $info.RedirectStandardInput = $true
    # .NET 的目前目錄與 PowerShell 的不同
    $info.WorkingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
    # 只影響子行程，不改變呼叫者的工作階段
    foreach ($name in $Environment.Keys) { $info.EnvironmentVariables[$name] = [string]$Environment[$name] }
    return $info
}

function Get-ProvisionPowerShell {
    return Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
}

function Invoke-ProvisionScript {
    param([string]$Path, [string[]]$Arguments = @(), [hashtable]$Environment = @{})
    $all = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $Path) + $Arguments
    $process = [Diagnostics.Process]::Start((New-ProvisionStartInfo (Get-ProvisionPowerShell) $all $Environment))
    try {
        $process.StandardInput.Close()
        $process.WaitForExit()
        return $process.ExitCode
    } finally {
        $process.Dispose()
    }
}

function Invoke-ProvisionCommand {
    param(
        [string]$File,
        [string[]]$Arguments = @(),
        [int[]]$SuccessCodes = @(0),
        [switch]$IgnoreExitCode,
        [int]$TimeoutSeconds = 1800
    )
    # 只有檔名時指定 System32，不使用目前目錄的同名程式
    if ($File -notmatch '[\\/]') { $File = Join-Path ([Environment]::SystemDirectory) $File }
    $label = [IO.Path]::GetFileName($File)
    $info = New-ProvisionStartInfo $File $Arguments
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.CreateNoWindow = $true
    $process = [Diagnostics.Process]::Start($info)
    try {
        $process.StandardInput.Close()
        # 同時讀取兩者，避免其中一個寫滿而停住
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            try { $process.Kill() } catch { Write-ProvisionWarning "無法結束 $label" }
            Stop-Provision 1 "$label 超過 $TimeoutSeconds 秒沒有完成"
        }
        # 留在背景的子行程可能不關閉輸出，不無限期等待
        $done = [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($output, $errors), 30000)
        if (-not $done) { Stop-Provision 1 "無法取得 $label 的完整輸出" }
        $result = [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $output.Result; Error = $errors.Result }
    } finally {
        $process.Dispose()
    }
    if (-not $IgnoreExitCode -and $SuccessCodes -notcontains $result.ExitCode) {
        $detail = if ($result.Error.Trim()) { $result.Error.Trim() } else { $result.Output.Trim() }
        Stop-Provision 1 "$label 執行失敗，結束碼為 $($result.ExitCode)：$detail"
    }
    return $result
}

# ---- 下載 ----

# HTTP 狀態碼；沒有收到回應時是 0。同時關閉回應，否則連線數用完後重試會停住
function Get-ProvisionHttpStatus {
    param([Exception]$Exception)
    while ($null -ne $Exception) {
        if ($Exception -is [Net.WebException] -and $null -ne $Exception.Response) {
            $status = [int]$Exception.Response.StatusCode
            $Exception.Response.Close()
            return $status
        }
        $Exception = $Exception.InnerException
    }
    return 0
}

# 取得網址，指定 File 時寫入檔案；回傳轉址後的網址。暫時的錯誤重試 3 次
function Invoke-ProvisionRequest {
    param([string]$Url, [string]$File = '')
    for ($attempt = 0; ; $attempt++) {
        $response = $null
        $target = $null
        try {
            $request = [Net.HttpWebRequest][Net.WebRequest]::Create($Url)
            $request.UserAgent = 'provision'
            $request.Timeout = 30000
            $request.ReadWriteTimeout = 60000
            $response = $request.GetResponse()
            if ($File) {
                $target = [IO.File]::Create($File)
                $response.GetResponseStream().CopyTo($target)
                if ($response.ContentLength -ge 0 -and $target.Length -ne $response.ContentLength) {
                    throw '收到的內容不完整'
                }
            }
            return $response.ResponseUri.AbsoluteUri
        } catch {
            $status = Get-ProvisionHttpStatus $_.Exception
            $permanent = $status -ge 400 -and $status -lt 500 -and $status -ne 408 -and $status -ne 429
            if ($permanent -or $attempt -ge 3) { throw }
        } finally {
            if ($null -ne $target) { $target.Dispose() }
            if ($null -ne $response) { $response.Close() }
        }
        Start-Sleep -Seconds ([Math]::Pow(2, $attempt))
    }
}

function Get-ProvisionDownload {
    param([string]$Url, [string]$Sha256, [string]$Name)
    $directory = Join-Path (Get-ProvisionTemp) 'download'
    [void][IO.Directory]::CreateDirectory($directory)
    $path = Join-Path $directory $Name
    try {
        [void](Invoke-ProvisionRequest $Url $path)
    } catch {
        Stop-Provision 1 "下載失敗：$Url（$(Get-ProvisionErrorText $_.Exception)）"
    }
    if ((Get-ProvisionFileHash $path) -cne $Sha256.ToLowerInvariant()) {
        [IO.File]::Delete($path)
        Stop-Provision 1 "校驗碼不符：$Url"
    }
    return $path
}

# ---- 系統、版本與該版的檔案 ----

function Get-ProvisionPlatform {
    if ($PSVersionTable.PSVersion.Major -ne 5) { Stop-Provision 3 '必須以 Windows PowerShell 5.1 執行' }
    if (-not [Environment]::Is64BitProcess) { Stop-Provision 3 '必須以 64 位元的 PowerShell 執行' }
    $environmentKey = 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
    $machine = (Get-ProvisionRegistryValue $environmentKey 'PROCESSOR_ARCHITECTURE').data
    if ($machine -ne 'AMD64') { Stop-Provision 3 "不支援的處理器架構：${machine}；只支援 x64" }
    $build = (Get-ProvisionRegistryValue $ProvisionSystemKey 'CurrentBuildNumber').data
    $type = (Get-ProvisionRegistryValue $ProvisionSystemKey 'InstallationType').data
    $edition = (Get-ProvisionRegistryValue $ProvisionSystemKey 'EditionID').data
    foreach ($platform in $ProvisionPlatforms) {
        if ([string]$platform.Build -eq $build -and $platform.Type -eq $type -and $platform.Editions -contains $edition) {
            return $platform.Id
        }
    }
    $supported = @($ProvisionPlatforms | ForEach-Object { $_.Id }) -join ' '
    Stop-Provision 3 "不支援的系統版本或版次：組建 ${build}、類型 ${type}、版次 ${edition}；支援 $supported"
}

# 讀取目錄的 VERSION：第一行是版本，第二行是來源
function Read-ProvisionVersion {
    param([string]$Directory)
    $path = Join-Path $Directory 'VERSION'
    $lines = [IO.File]::ReadAllLines($path, $ProvisionUtf8)
    if ($lines.Length -lt 2 -or $lines[0] -cnotmatch "\A$ProvisionVersionPattern\z" -or
        @('指定', '自動選') -cnotcontains $lines[1]) {
        Stop-Provision 4 "$path 的內容不完整"
    }
    return [pscustomobject]@{ Version = $lines[0]; Source = $lines[1] }
}

# 輸出 SHA256SUMS 的每一行：Hash 與 Path
function Get-ProvisionManifest {
    param([string]$Directory)
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $Directory 'SHA256SUMS'), $ProvisionUtf8)) {
        if ($line -cmatch '\A([0-9a-f]{64})  (.+)\z') { [pscustomobject]@{ Hash = $Matches[1]; Path = $Matches[2] } }
    }
}

# 發佈的檔案都在同一層；拒絕其他形式，避免寫到目錄外
function Assert-ProvisionFileName {
    param([string]$Name)
    if ($Name -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\z') { Stop-Provision 4 'SHA256SUMS 有不正確的檔名' }
}

function Get-ProvisionFileList {
    param([object]$Run)
    foreach ($entry in @(Get-ProvisionManifest $Run.Directory)) {
        if (-not $entry.Path.StartsWith('windows/', [StringComparison]::Ordinal)) { continue }
        $name = $entry.Path.Substring(8)
        Assert-ProvisionFileName $name
        [pscustomobject]@{ Name = $name; Hash = $entry.Hash }
    }
}

function Get-ProvisionFile {
    param([object]$Run, [string]$Name)
    Assert-ProvisionFileName $Name
    $path = Join-Path $Run.Directory $Name
    if ([IO.File]::Exists($path)) { return $path }
    if ($Run.Package) { Stop-Provision 4 "整包缺少 ${Name}，請重新下載" }
    $entries = @(Get-ProvisionFileList $Run | Where-Object { $_.Name -ceq $Name })
    if ($entries.Count -eq 0) { Stop-Provision 4 "版本 $($Run.Version) 沒有 $Name" }
    $base = if ($env:PROVISION_RAW_URL) { $env:PROVISION_RAW_URL } else { 'https://raw.githubusercontent.com/flysangel/provision' }
    try {
        [void](Invoke-ProvisionRequest "$base/v$($Run.Version)/windows/$Name" "$path.part")
    } catch {
        Stop-Provision 4 "下載失敗：${Name}（$(Get-ProvisionErrorText $_.Exception)）"
    }
    if ((Get-ProvisionFileHash "$path.part") -cne $entries[0].Hash) {
        [IO.File]::Delete("$path.part")
        Stop-Provision 4 "校驗碼不符：$Name"
    }
    [IO.File]::Move("$path.part", $path)
    return $path
}

function Get-ProvisionLatestVersion {
    param([string]$ReleaseUrl)
    try {
        $url = Invoke-ProvisionRequest "$ReleaseUrl/latest"
    } catch {
        Stop-Provision 4 "無法得知最新的已發佈版本（$(Get-ProvisionErrorText $_.Exception)）"
    }
    if ($url -cnotmatch "/releases/tag/v($ProvisionVersionPattern)\z") { Stop-Provision 4 '無法得知最新的已發佈版本' }
    return $Matches[1]
}

function Test-ProvisionSamePath {
    param([string]$Left, [string]$Right)
    try {
        return [IO.Path]::GetFullPath($Left).TrimEnd('\') -eq [IO.Path]::GetFullPath($Right).TrimEnd('\')
    } catch {
        return $false
    }
}

# contracts/scripts.md「單支腳本的行為順序」的步驟 1 到 4
function Initialize-ProvisionRun {
    param(
        [string]$Name,
        [string]$Version = '',
        [string[]]$Arguments = @(),
        [switch]$AllowStandardUser,
        [switch]$ForDownload
    )
    if (-not $PSCommandPath) { Stop-Provision 2 '必須先存成檔案，再以 powershell.exe -File 執行' }
    $here = [IO.Path]::GetDirectoryName($PSCommandPath)
    $complete = [IO.File]::Exists((Join-Path $here 'VERSION')) -and [IO.File]::Exists((Join-Path $here 'SHA256SUMS'))
    # 同一趟的後續步驟：版本已決定
    $inside = $complete -and $env:PROVISION_RUN_DIR -and (Test-ProvisionSamePath $env:PROVISION_RUN_DIR $here)

    # 1. 參數
    $requested = ''
    if (-not $inside) {
        $requested = if ($Version) { $Version } else { [string]$env:PROVISION_VERSION }
        if ($requested) {
            if ($requested -cnotmatch "\Av?($ProvisionVersionPattern)\z") {
                Stop-Provision 2 '版本格式必須是 X.Y.Z 或 vX.Y.Z'
            }
            $requested = $Matches[1]
        }
    }

    # 2. 系統與權限
    $platform = Get-ProvisionPlatform
    if (-not $AllowStandardUser -and -not (Test-ProvisionAdministrator)) {
        Stop-Provision 1 '需要以系統管理員或 SYSTEM 執行'
    }

    # 3. 版本
    $run = [pscustomobject]@{
        Name = $Name; Version = ''; Source = ''; Directory = $here; Platform = $platform; Package = $false
    }
    if ($complete) {
        $known = Read-ProvisionVersion $here
        $run.Version = $known.Version
        $run.Source = $known.Source
        if ($inside) { return $run }
        if ($requested -and $requested -cne $run.Version) {
            Stop-Provision 2 "這一包是版本 $($run.Version)，與指定的 $requested 不同"
        }
        if (-not $ForDownload) {
            $run.Package = $true
            Write-ProvisionLine "provision 版本：$($run.Version)（$($run.Source)）"
            return $run
        }
    }
    $releaseUrl = if ($env:PROVISION_RELEASE_URL) { $env:PROVISION_RELEASE_URL } else { 'https://github.com/flysangel/provision/releases' }
    if (-not $run.Version) {
        $run.Version = if ($requested) { $requested } else { Get-ProvisionLatestVersion $releaseUrl }
        $run.Source = if ($requested) { '指定' } else { '自動選' }
    }
    $run.Directory = Join-Path (Get-ProvisionTemp) 'run'
    [void][IO.Directory]::CreateDirectory($run.Directory)
    try {
        [void](Invoke-ProvisionRequest "$releaseUrl/download/v$($run.Version)/SHA256SUMS" (Join-Path $run.Directory 'SHA256SUMS'))
    } catch {
        Stop-Provision 4 "版本 $($run.Version) 不存在或無法下載（$(Get-ProvisionErrorText $_.Exception)）"
    }
    [IO.File]::WriteAllText((Join-Path $run.Directory 'VERSION'), "$($run.Version)`n$($run.Source)`n", $ProvisionUtf8)
    Write-ProvisionLine "provision 版本：$($run.Version)（$($run.Source)）"

    # 4. 自己的內容與該版不同時，交給該版執行
    $entries = @(Get-ProvisionFileList $run | Where-Object { $_.Name -ceq "$Name.ps1" })
    if ($entries.Count -eq 0) { Stop-Provision 4 "版本 $($run.Version) 沒有 $Name.ps1" }
    if ((Get-ProvisionFileHash $PSCommandPath) -cne $entries[0].Hash) {
        $file = Get-ProvisionFile $run "$Name.ps1"
        $script:ProvisionContext.Delegated = $true
        Stop-Provision (Invoke-ProvisionScript $file $Arguments @{ PROVISION_RUN_DIR = $run.Directory })
    }
    return $run
}

# ---- 登錄 ----
# 直接使用 .NET：登錄的 cmdlet 與 Split-Path 會把機碼名稱中的 / 當成分隔（例如 SCHANNEL 的 RC4 128/128）

# 機碼不存在時回傳 $null；呼叫者要 Dispose
function Open-ProvisionKey {
    param([string]$Path, [switch]$Write, [switch]$Create, [switch]$FullControl)
    $hive, $sub = $Path.Split([char[]]'\', 2)
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]$ProvisionHives[$hive], [Microsoft.Win32.RegistryView]::Registry64)
    if ($Create) { return $base.CreateSubKey($sub) }
    if ($FullControl) {
        return $base.OpenSubKey($sub, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
            [Security.AccessControl.RegistryRights]::FullControl)
    }
    return $base.OpenSubKey($sub, [bool]$Write)
}

function Get-ProvisionParentKey {
    param([string]$Path)
    return $Path.Substring(0, $Path.LastIndexOf('\'))
}

# 刪除機碼與它的全部內容；不存在時不做事
function Remove-ProvisionKeyTree {
    param([string]$Path)
    $parent = Open-ProvisionKey (Get-ProvisionParentKey $Path) -Write
    if ($null -eq $parent) { return }
    try {
        $parent.DeleteSubKeyTree($Path.Substring($Path.LastIndexOf('\') + 1), $false)
    } finally {
        $parent.Dispose()
    }
}

# 最上層的不存在機碼；全部存在時是 $null
function Get-ProvisionMissingKey {
    param([string]$Path)
    $missing = $null
    while ($Path.Contains('\')) {
        $key = Open-ProvisionKey $Path
        if ($null -ne $key) {
            $key.Dispose()
            break
        }
        $missing = $Path
        $Path = Get-ProvisionParentKey $Path
    }
    return $missing
}

# 由 Path 往上到 Top，刪除空的機碼；遇到還有內容的就停止
function Remove-ProvisionEmptyKey {
    param([string]$Path, [string]$Top)
    while ($Path.Length -ge $Top.Length) {
        $key = Open-ProvisionKey $Path
        if ($null -ne $key) {
            $empty = $key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0
            $key.Dispose()
            if (-not $empty) { return }
            $parent = Open-ProvisionKey (Get-ProvisionParentKey $Path) -Write
            try {
                # 這段期間多出子機碼時會失敗，不會刪除它們
                $parent.DeleteSubKey($Path.Substring($Path.LastIndexOf('\') + 1), $false)
            } finally {
                $parent.Dispose()
            }
        }
        $Path = Get-ProvisionParentKey $Path
    }
}

# 讀取一個存在的值，回傳 kind 與可寫成 JSON 的 data
function Read-ProvisionRegistryData {
    param([Microsoft.Win32.RegistryKey]$Key, [string]$Name)
    $kind = [string]$Key.GetValueKind($Name)
    $value = $Key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $data = $null
    if (($kind -eq 'String' -or $kind -eq 'ExpandString') -and $value -is [string]) {
        $data = [string]$value
    } elseif (($kind -eq 'DWord' -and $value -is [int]) -or ($kind -eq 'QWord' -and $value -is [long])) {
        $data = [string]$value
    } elseif ($kind -eq 'MultiString' -and $value -is [string[]]) {
        $data = $value
    } elseif (($kind -eq 'Binary' -or $kind -eq 'None') -and $value -is [byte[]]) {
        $data = [Convert]::ToBase64String($value)
    } else {
        throw "無法記錄登錄值 $($Key.Name) 的 ${Name}：不支援的型別"
    }
    return [pscustomobject]@{ kind = $kind; data = $data }
}

function Write-ProvisionRegistryData {
    param([Microsoft.Win32.RegistryKey]$Key, [string]$Name, [string]$Kind, [object]$Data)
    $type = [Microsoft.Win32.RegistryValueKind]$Kind
    if ($Kind -eq 'DWord') {
        $Key.SetValue($Name, [int]$Data, $type)
    } elseif ($Kind -eq 'QWord') {
        $Key.SetValue($Name, [long]$Data, $type)
    } elseif ($Kind -eq 'MultiString') {
        [string[]]$lines = @($Data)
        $Key.SetValue($Name, $lines, $type)
    } elseif ($Kind -eq 'Binary' -or $Kind -eq 'None') {
        [byte[]]$bytes = [Convert]::FromBase64String([string]$Data)
        $Key.SetValue($Name, $bytes, $type)
    } else {
        $Key.SetValue($Name, [string]$Data, $type)
    }
}

# 比較用的文字；個數可區分空陣列與一個空字串
function Get-ProvisionDataText {
    param([string]$Kind, [object]$Data)
    $lines = @($Data)
    return "$Kind|$($lines.Count)|" + ($lines -join "`0")
}

function New-ProvisionRegistrySnapshot {
    param([string]$Path, [string]$Name, [string]$Kind = '', [object]$Data = $null, [string]$MissingFrom = '')
    return [pscustomobject]@{
        path = $Path; name = $Name; exists = [bool]$Kind; kind = $Kind; data = $Data; missing_from = $MissingFrom
    }
}

function Get-ProvisionRegistryValue {
    param([string]$Path, [string]$Name)
    $snapshot = New-ProvisionRegistrySnapshot $Path $Name
    $key = Open-ProvisionKey $Path
    if ($null -eq $key) {
        # 還原時只刪除原本不存在的層級
        $snapshot.missing_from = [string](Get-ProvisionMissingKey $Path)
        return $snapshot
    }
    try {
        if ($key.GetValueNames() -contains $Name) {
            $value = Read-ProvisionRegistryData $key $Name
            $snapshot.exists = $true
            $snapshot.kind = $value.kind
            $snapshot.data = $value.data
        }
    } finally {
        $key.Dispose()
    }
    return $snapshot
}

function Set-ProvisionRegistryValue {
    param([string]$Path, [string]$Name, [string]$Kind, [object]$Data)
    $key = Open-ProvisionKey $Path -Create
    try {
        Write-ProvisionRegistryData $key $Name $Kind $Data
    } finally {
        $key.Dispose()
    }
}

function Remove-ProvisionRegistryValue {
    param([string]$Path, [string]$Name)
    $key = Open-ProvisionKey $Path -Write
    if ($null -eq $key) { return }
    try {
        $key.DeleteValue($Name, $false)
    } finally {
        $key.Dispose()
    }
}

function Test-ProvisionRegistryValue {
    param([object]$Snapshot)
    $now = Get-ProvisionRegistryValue $Snapshot.path $Snapshot.name
    if (-not $Snapshot.exists -or -not $now.exists) { return $Snapshot.exists -eq $now.exists }
    return (Get-ProvisionDataText $now.kind $now.data) -ceq (Get-ProvisionDataText $Snapshot.kind $Snapshot.data)
}

function Restore-ProvisionRegistryValue {
    param([object]$Snapshot)
    if ($Snapshot.exists) {
        if (-not (Test-ProvisionRegistryValue $Snapshot)) {
            Set-ProvisionRegistryValue $Snapshot.path $Snapshot.name $Snapshot.kind $Snapshot.data
        }
        return
    }
    Remove-ProvisionRegistryValue $Snapshot.path $Snapshot.name
    if ($Snapshot.missing_from) { Remove-ProvisionEmptyKey $Snapshot.path $Snapshot.missing_from }
}

# subkeys 是相對路徑，'' 是最上層；上層一定排在下層之前
function Get-ProvisionRegistryTree {
    param([string]$Path)
    $subkeys = [Collections.ArrayList]::new()
    $entries = [Collections.ArrayList]::new()
    $missing = [string](Get-ProvisionMissingKey $Path)
    $queue = [Collections.Generic.Queue[string]]::new()
    if (-not $missing) { $queue.Enqueue('') }
    while ($queue.Count -gt 0) {
        $relative = $queue.Dequeue()
        $full = if ($relative) { "$Path\$relative" } else { $Path }
        $key = Open-ProvisionKey $full
        if ($null -eq $key) { throw "讀取時機碼消失：$full" }
        try {
            [void]$subkeys.Add($relative)
            foreach ($name in $key.GetValueNames()) {
                $value = Read-ProvisionRegistryData $key $name
                [void]$entries.Add([pscustomobject]@{ key = $relative; name = $name; kind = $value.kind; data = $value.data })
            }
            foreach ($name in $key.GetSubKeyNames()) {
                $queue.Enqueue($(if ($relative) { "$relative\$name" } else { $name }))
            }
        } finally {
            $key.Dispose()
        }
    }
    return [pscustomobject]@{
        path = $Path; exists = -not $missing; missing_from = $missing
        subkeys = $subkeys.ToArray(); entries = $entries.ToArray()
    }
}

# 機碼與值對應到內容的索引；名稱不分大小寫
function Get-ProvisionTreeIndex {
    param([object]$Tree)
    $index = [Collections.Hashtable]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($relative in @($Tree.subkeys)) { $index["key`0$relative"] = '' }
    foreach ($entry in @($Tree.entries)) {
        $index["value`0$($entry.key)`0$($entry.name)"] = Get-ProvisionDataText $entry.kind $entry.data
    }
    return $index
}

function Test-ProvisionRegistryTree {
    param([object]$Snapshot)
    $wanted = Get-ProvisionTreeIndex $Snapshot
    $now = Get-ProvisionTreeIndex (Get-ProvisionRegistryTree $Snapshot.path)
    if ($wanted.Count -ne $now.Count) { return $false }
    foreach ($id in $wanted.Keys) {
        if (-not $now.ContainsKey($id) -or $now[$id] -cne $wanted[$id]) { return $false }
    }
    return $true
}

# 只改動不同的部分，保留既有機碼的權限
function Restore-ProvisionRegistryTree {
    param([object]$Snapshot)
    $path = $Snapshot.path
    if (-not $Snapshot.exists) {
        Remove-ProvisionKeyTree $path
        if ($Snapshot.missing_from) { Remove-ProvisionEmptyKey $path $Snapshot.missing_from }
        return
    }
    $wanted = Get-ProvisionTreeIndex $Snapshot
    $current = Get-ProvisionRegistryTree $path
    $now = Get-ProvisionTreeIndex $current
    foreach ($entry in $current.entries) {
        if ($wanted.ContainsKey("key`0$($entry.key)") -and -not $wanted.ContainsKey("value`0$($entry.key)`0$($entry.name)")) {
            Remove-ProvisionRegistryValue $(if ($entry.key) { "$path\$($entry.key)" } else { $path }) $entry.name
        }
    }
    foreach ($relative in $current.subkeys) {
        if (-not $wanted.ContainsKey("key`0$relative")) { Remove-ProvisionKeyTree "$path\$relative" }
    }
    foreach ($relative in @($Snapshot.subkeys)) {
        if (-not $now.ContainsKey("key`0$relative")) {
            (Open-ProvisionKey $(if ($relative) { "$path\$relative" } else { $path }) -Create).Dispose()
        }
    }
    foreach ($entry in @($Snapshot.entries)) {
        $id = "value`0$($entry.key)`0$($entry.name)"
        if (-not $now.ContainsKey($id) -or $now[$id] -cne $wanted[$id]) {
            $full = if ($entry.key) { "$path\$($entry.key)" } else { $path }
            Set-ProvisionRegistryValue $full $entry.name $entry.kind $entry.data
        }
    }
}

# ---- 原值記錄與狀態（data-model.md「原值記錄」） ----

function Get-ProvisionStateDirectory {
    # 不使用環境變數的值，它可由呼叫者改變
    return $ProvisionStateDirectory.Replace('%ProgramData%', [Environment]::GetFolderPath('CommonApplicationData'))
}

function Get-ProvisionItemKey {
    return "$ProvisionStateKey\$($script:ProvisionContext.Item)"
}

# 建立狀態目錄與登錄機碼，並設定權限
function Initialize-ProvisionStateStore {
    $directory = Get-ProvisionStateDirectory
    foreach ($path in @([IO.Path]::GetDirectoryName($directory), $directory)) {
        Assert-ProvisionDirectory $path
        if ([IO.Directory]::Exists($path)) {
            [IO.Directory]::SetAccessControl($path, (New-ProvisionDirectorySecurity))
        } else {
            [void][IO.Directory]::CreateDirectory($path, (New-ProvisionDirectorySecurity))
            # 剛好有人先建立時，CreateDirectory 不會失敗
            Assert-ProvisionDirectory $path
        }
    }
    $security = [Security.AccessControl.RegistrySecurity]::new()
    $security.SetAccessRuleProtection($true, $false)
    foreach ($sid in $ProvisionTrustedSids) {
        $security.AddAccessRule([Security.AccessControl.RegistryAccessRule]::new(
                [Security.Principal.SecurityIdentifier]$sid, 'FullControl', 'ContainerInherit', 'None', 'Allow'))
    }
    (Open-ProvisionKey $ProvisionStateKey -Create).Dispose()
    $key = Open-ProvisionKey $ProvisionStateKey -FullControl
    try {
        $key.SetAccessControl($security)
    } finally {
        $key.Dispose()
    }
}

function Set-ProvisionStatus {
    param([string]$Status)
    Initialize-ProvisionStateStore
    $path = Get-ProvisionItemKey
    $key = Open-ProvisionKey $path -Create
    try {
        $key.SetValue('Status', $Status, [Microsoft.Win32.RegistryValueKind]::String)
        # 斷電後仍要知道系統改動過
        $key.Flush()
    } finally {
        $key.Dispose()
    }
    if ((Get-ProvisionRegistryValue $path 'Status').data -cne $Status) { throw "無法把狀態設為 $Status" }
}

# 由本專案安裝且還沒有還原的產品代碼或能力名稱；沒有狀態時不輸出，因此不會移除軟體
function Get-ProvisionInstalled {
    $path = Get-ProvisionItemKey
    if (@('applying', 'applied') -cnotcontains (Get-ProvisionRegistryValue $path 'Status').data) { return }
    (Get-ProvisionRegistryValue $path 'Installed').data | Where-Object { $_ }
}

function Set-ProvisionInstalled {
    param([string[]]$Names = @())
    $path = Get-ProvisionItemKey
    Set-ProvisionRegistryValue $path 'Installed' 'MultiString' $Names
    if (-not (Test-ProvisionRegistryValue (New-ProvisionRegistrySnapshot $path 'Installed' 'MultiString' $Names))) {
        throw '無法記下安裝的軟體'
    }
}

# 記錄有效時回傳內容，否則是 $null；無法讀取檔案時丟出例外，不當成遺失
function Read-ProvisionRecord {
    param([string]$Path, [string]$Hash)
    if (-not $Hash -or -not [IO.File]::Exists($Path)) { return $null }
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ((Get-ProvisionBytesHash $bytes) -cne $Hash) { return $null }
    try {
        $record = ConvertFrom-Json -InputObject $ProvisionUtf8Strict.GetString($bytes)
    } catch {
        return $null
    }
    if ($record -isnot [Management.Automation.PSCustomObject]) { return $null }
    foreach ($field in 'schema', 'item', 'platform', 'recorded_at', 'original') {
        if ($null -eq $record.PSObject.Properties[$field] -or $null -eq $record.$field) { return $null }
    }
    if ($record.schema -ne 1 -or $record.item -cne $script:ProvisionContext.Item) { return $null }
    return $record
}

# 回傳 Status、Active（套用過且還沒有還原）與 Record（無效時是 $null）
function Read-ProvisionState {
    $directory = Get-ProvisionStateDirectory
    Assert-ProvisionDirectory ([IO.Path]::GetDirectoryName($directory))
    Assert-ProvisionDirectory $directory
    $path = Get-ProvisionItemKey
    $status = [string](Get-ProvisionRegistryValue $path 'Status').data
    $hash = [string](Get-ProvisionRegistryValue $path 'RecordSha256').data
    $file = Join-Path $directory "$($script:ProvisionContext.Item).json"
    if (@('', 'applying', 'applied', 'restored') -cnotcontains $status) { throw "$path 的 Status 不正確" }
    $record = $null
    if ($status -ceq 'applying' -or $status -ceq 'applied') {
        $record = Read-ProvisionRecord $file $hash
        if ($null -eq $record) {
            # 設為 applying 之後、改名之前中斷：完成改名
            $record = Read-ProvisionRecord "$file.pending" $hash
            if ($null -ne $record) {
                [IO.File]::Delete($file)
                [IO.File]::Move("$file.pending", $file)
            }
        }
        $active = $true
    } else {
        # 登錄沒有狀態但有記錄檔：視為套用過、記錄無效。只有 .pending 時還沒有改動過系統
        $active = $status -ceq '' -and [IO.File]::Exists($file)
    }
    return [pscustomobject]@{ Status = $status; Active = $active; Record = $record }
}

# 寫下原值並把狀態設為 applying；回傳讀回的記錄。這時還沒有改動系統
function Save-ProvisionRecord {
    param([object]$Run, [object]$Original)
    if ($null -eq $Original -or $Original -is [array]) { throw 'ReadOriginal 必須回傳一個物件' }
    Initialize-ProvisionStateStore
    $file = Join-Path (Get-ProvisionStateDirectory) "$($script:ProvisionContext.Item).json"
    $json = ConvertTo-ProvisionJson ([ordered]@{
            schema      = 1
            item        = $script:ProvisionContext.Item
            platform    = $Run.Platform
            recorded_at = [DateTime]::UtcNow.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [Globalization.CultureInfo]::InvariantCulture)
            original    = $Original
        })
    $bytes = $ProvisionUtf8Strict.GetBytes($json)
    $hash = Get-ProvisionBytesHash $bytes
    [IO.File]::Delete("$file.pending")
    $stream = [IO.File]::Open("$file.pending", [IO.FileMode]::CreateNew)
    try {
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
    } finally {
        $stream.Dispose()
    }
    $record = Read-ProvisionRecord "$file.pending" $hash
    # 再次轉成 JSON 仍相同，才確定還原時得到的內容與現在相同
    if ($null -eq $record -or (ConvertTo-ProvisionJson $record) -cne $json) { throw '原值記錄讀回後不同' }

    $path = Get-ProvisionItemKey
    [IO.File]::Delete($file)
    Set-ProvisionRegistryValue $path 'RecordSha256' 'String' $hash
    Set-ProvisionRegistryValue $path 'Version' 'String' $Run.Version
    Set-ProvisionInstalled @()
    Set-ProvisionStatus 'applying'
    [IO.File]::Move("$file.pending", $file)
    return $record
}

# ---- 設定項目的流程（data-model.md「狀態轉換」） ----

function Complete-ProvisionItem {
    param([string]$Result, [string]$Reason)
    $script:ProvisionContext.Result = $Result
    $script:ProvisionContext.Reason = $Reason
    Write-ProvisionLine "${Result}：$Reason"
}

# 執行檢查用的 scriptblock，輸出每個未達成的說明
function Get-ProvisionUnmet {
    param([scriptblock]$Test, [object[]]$Arguments = @())
    & $Test @Arguments | Where-Object { $_ } | ForEach-Object { [string]$_ }
}

function Invoke-ProvisionApply {
    param([object]$Run, [hashtable]$Definition)
    if ($null -ne $Definition.SkipApply) {
        $reasons = @(Get-ProvisionUnmet $Definition.SkipApply)
        if ($reasons.Count -gt 0) {
            Complete-ProvisionItem '略過' ($reasons -join '；')
            return
        }
    }
    $state = Read-ProvisionState
    $unmet = @(Get-ProvisionUnmet $Definition.TestApplied)
    $changed = $unmet.Count -gt 0
    $prepared = $null
    if ($changed -and $null -ne $Definition.Prepare) { $prepared = & $Definition.Prepare }

    $original = $null
    if (-not $state.Active) {
        $original = (Save-ProvisionRecord $Run (& $Definition.ReadOriginal)).original
    } else {
        if ($null -ne $state.Record) {
            $original = $state.Record.original
        } else {
            Write-ProvisionWarning '原值記錄遺失或損壞，不重寫記錄；之後還原會使用預設值'
        }
        if ($changed) { Set-ProvisionStatus 'applying' }
    }
    if ($changed) {
        $null = & $Definition.Apply $original $prepared
        $unmet = @(Get-ProvisionUnmet $Definition.TestApplied)
        if ($unmet.Count -gt 0) { Stop-Provision 1 "套用後讀回的狀態不符：$($unmet -join '；')" }
    }
    Set-ProvisionStatus 'applied'
    Set-ProvisionRegistryValue (Get-ProvisionItemKey) 'Version' 'String' $Run.Version
    if (-not $changed) {
        Complete-ProvisionItem '略過' '已經是預期狀態'
        return
    }
    Complete-ProvisionItem '成功' "已套用 $($Run.Name)"
    if ($Definition.RebootMessage) { Write-ProvisionLine "需要重開機後才會生效：$($Definition.RebootMessage)" }
}

function Invoke-ProvisionRestore {
    param([object]$Run, [hashtable]$Definition)
    $state = Read-ProvisionState
    if (-not $state.Active) {
        Complete-ProvisionItem '略過' $(if ($state.Status) { '已經還原過' } else { '沒有套用過' })
        return
    }
    if ($null -ne $Definition.RestoreRunner -and $env:PROVISION_DIRECT_RESTORE -cne '1') {
        $outcomes = @(& $Definition.RestoreRunner $Run | Where-Object { $null -ne $_ })
        if ($outcomes.Count -ne 1) { Stop-Provision 1 '還原沒有回報結果' }
        if ($outcomes[0].result -ceq '失敗') { Stop-Provision 1 $outcomes[0].reason }
        if ((Read-ProvisionState).Status -cne 'restored') { Stop-Provision 1 '還原後的狀態不是 restored' }
        Complete-ProvisionItem $outcomes[0].result $outcomes[0].reason
        return
    }

    $isDefault = $null -eq $state.Record
    $note = ''
    if ($isDefault) {
        $default = if ($null -ne $Definition.GetDefault) { & $Definition.GetDefault $Run.Platform } else { $null }
        if ($null -eq $default) {
            Stop-Provision 1 "原值記錄遺失或損壞，而 $($Run.Platform) 的預設值尚未量測，沒有改動系統"
        }
        $original = ConvertFrom-Json -InputObject (ConvertTo-ProvisionJson $default)
        $note = '；原值記錄遺失或損壞，使用 Windows 預設值'
        Write-ProvisionWarning '原值記錄遺失或損壞，改用 Windows 預設值'
    } else {
        $original = $state.Record.original
    }
    $arguments = @($original, $isDefault)
    $changed = @(Get-ProvisionUnmet $Definition.TestRestored $arguments).Count -gt 0
    # 值都相同時仍執行，才會清除套用時留下的空機碼
    $null = & $Definition.Restore $original $isDefault
    $unmet = @(Get-ProvisionUnmet $Definition.TestRestored $arguments)
    if ($unmet.Count -gt 0) { Stop-Provision 1 "還原後讀回的狀態不符：$($unmet -join '；')" }

    # 先改狀態再刪記錄：中途中斷時不會變成「記錄遺失」
    Set-ProvisionStatus 'restored'
    Set-ProvisionInstalled @()
    $file = Join-Path (Get-ProvisionStateDirectory) "$($Run.Name).json"
    [IO.File]::Delete($file)
    [IO.File]::Delete("$file.pending")
    Complete-ProvisionItem '成功' "已還原 $($Run.Name)$note"
    if ($changed -and $Definition.RebootMessage) {
        Write-ProvisionLine "需要重開機後才會生效：$($Definition.RebootMessage)"
    }
}

# 設定項目的入口；用法見檔案開頭。會結束腳本
function Invoke-ProvisionItem {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Action,
        [string]$Version = '',
        [Parameter(Mandatory = $true)][scriptblock]$ReadOriginal,
        [Parameter(Mandatory = $true)][scriptblock]$TestApplied,
        [Parameter(Mandatory = $true)][scriptblock]$Apply,
        [Parameter(Mandatory = $true)][scriptblock]$Restore,
        [Parameter(Mandatory = $true)][scriptblock]$TestRestored,
        [scriptblock]$GetDefault = $null,
        [scriptblock]$SkipApply = $null,
        [scriptblock]$Prepare = $null,
        [scriptblock]$RestoreRunner = $null,
        [string]$RebootMessage = ''
    )
    $definition = @{
        ReadOriginal = $ReadOriginal; TestApplied = $TestApplied; Apply = $Apply; Restore = $Restore
        TestRestored = $TestRestored; GetDefault = $GetDefault; SkipApply = $SkipApply; Prepare = $Prepare
        RestoreRunner = $RestoreRunner; RebootMessage = $RebootMessage
    }
    Invoke-ProvisionMain {
        $script:ProvisionContext.Item = $Name
        $run = Initialize-ProvisionRun -Name $Name -Version $Version -Arguments @($Action)
        if ($Action -eq 'restore') {
            Invoke-ProvisionRestore $run $definition
        } else {
            Invoke-ProvisionApply $run $definition
        }
    }
}

# 供 RestoreRunner 使用：把這支腳本放到狀態目錄下，回傳另一個行程執行還原所需的 Execute 與 Arguments。
# 不放在暫存目錄，因為前景可能因連線中斷而先結束
function New-ProvisionRestoreJob {
    param([object]$Run)
    Initialize-ProvisionStateStore
    $directory = Join-Path (Get-ProvisionStateDirectory) "$($Run.Name).restore"
    if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory, $true) }
    [void][IO.Directory]::CreateDirectory($directory)
    $script = Join-Path $directory "$($Run.Name).ps1"
    $result = Join-Path $directory 'result.json'
    [IO.File]::Copy($PSCommandPath, $script)
    foreach ($name in 'VERSION', 'SHA256SUMS') {
        [IO.File]::Copy((Join-Path $Run.Directory $name), (Join-Path $directory $name))
    }
    $command = @(
        "`$env:PROVISION_RUN_DIR = '$($directory.Replace("'", "''"))'"
        "`$env:PROVISION_RESULT_FILE = '$($result.Replace("'", "''"))'"
        "`$env:PROVISION_DIRECT_RESTORE = '1'"
        "& '$($script.Replace("'", "''"))' restore"
        'exit $LASTEXITCODE'
    ) -join "`n"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    return [pscustomobject]@{
        Directory  = $directory
        ResultFile = $result
        Execute    = Get-ProvisionPowerShell
        Arguments  = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
    }
}
# provision:common end

# 檔頭的 reboot 是 yes，為了實測重開機後仍可連線；套用後不需要重開機，所以沒有 RebootMessage。

$CapabilityNames = @('OpenSSH.Client~~~~0.0.1.0', 'OpenSSH.Server~~~~0.0.1.0')
$ServiceKey = 'HKLM\SYSTEM\CurrentControlSet\Services\sshd'
$UpdatePolicyKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
$RuleName = 'provision-openssh-22'
$TaskName = 'provision-openssh-restore'
# 沒有量測依據的初始值。前景先放棄等待，工作仍可在自己的時限內完成
$WaitMinutes = 45
$TaskMinutes = 60

# 記錄遺失時的預設值，2026-12-31 由四個系統乾淨的 VM 量測；沒有列出的系統在還原時會於改動前停止。
# 格式與 ReadOriginal 相同
$OpensshDefaults = @{
    'windows-server-2022' = @{
        installed = @('OpenSSH.Client~~~~0.0.1.0')
        service   = @{ exists = $false; start = ''; running = $false }
        rule      = @{ exists = $false; enabled = $false; profiles = '' }
    }
    'windows-server-2025' = @{
        installed = @('OpenSSH.Client~~~~0.0.1.0', 'OpenSSH.Server~~~~0.0.1.0')
        service   = @{ exists = $true; start = 'demand'; running = $false }
        rule      = @{ exists = $false; enabled = $false; profiles = '' }
    }
    'windows-10-22h2' = @{
        installed = @('OpenSSH.Client~~~~0.0.1.0')
        service   = @{ exists = $false; start = ''; running = $false }
        rule      = @{ exists = $false; enabled = $false; profiles = '' }
    }
    'windows-11-24h2' = @{
        installed = @('OpenSSH.Client~~~~0.0.1.0')
        service   = @{ exists = $false; start = ''; running = $false }
        rule      = @{ exists = $false; enabled = $false; profiles = '' }
    }
}

# ---- 能力 ----

function Get-OpensshWsusHint {
    if ((Get-ProvisionRegistryValue $script:UpdatePolicyKey 'UseWUServer').data -ne '1') { return '' }
    return '；這台機器指向 WSUS，它可能沒有提供 OpenSSH'
}

# InstallPending 表示已安裝、等待重開機完成
function Test-OpensshPresent {
    param([string]$State)
    return @('Installed', 'InstallPending') -contains $State
}

# 依序輸出 Client 與 Server 的 name 與 state；Windows 沒有列出時視為 NotPresent
function Get-OpensshCapability {
    try {
        $found = @(Get-WindowsCapability -Online -Name 'OpenSSH.*' -ErrorAction Stop)
    } catch {
        Stop-Provision 1 "無法讀取 OpenSSH 的安裝狀態：$(Get-ProvisionErrorText $_.Exception)$(Get-OpensshWsusHint)"
    }
    foreach ($default in $script:CapabilityNames) {
        $prefix = $default.Split('~')[0] + '~*'
        $candidates = @($found | Where-Object { $_.Name -like $prefix })
        $candidates = @($candidates | Where-Object { Test-OpensshPresent ([string]$_.State) }) + $candidates
        if ($candidates.Count -gt 0) {
            [pscustomobject]@{ name = [string]$candidates[0].Name; state = [string]$candidates[0].State }
        } else {
            [pscustomobject]@{ name = $default; state = 'NotPresent' }
        }
    }
}

function Get-OpensshCapabilityState {
    param([string]$Name)
    $found = @(Get-OpensshCapability | Where-Object { $_.name -eq $Name })
    if ($found.Count -eq 0) { return 'NotPresent' }
    return $found[0].state
}

function Install-OpensshCapability {
    param([string]$Name, [object]$Original)
    $failure = ''
    try {
        $null = Add-WindowsCapability -Online -Name $Name -ErrorAction Stop
    } catch {
        $failure = "無法安裝 ${Name}：$(Get-ProvisionErrorText $_.Exception)$(Get-OpensshWsusHint)"
    }
    # 回報失敗時仍可能已經裝上；這時也要記下，還原才會移除
    $added = $true
    if ($failure) {
        try { $added = Test-OpensshPresent (Get-OpensshCapabilityState $Name) } catch { $added = $false }
    }
    # 原本就有、套用後被使用者移除的能力，補裝後不算由本專案安裝（FR-017）
    $wasPresent = $null -ne $Original -and @($Original.installed) -contains $Name
    $known = @(Get-ProvisionInstalled)
    if ($added -and -not $wasPresent -and $known -notcontains $Name) { Set-ProvisionInstalled ($known + $Name) }
    if ($failure) { Stop-Provision 1 $failure }
}

# ---- sshd 服務 ----

# start 是 sc.exe 使用的名稱：auto、delayed-auto、demand、disabled
function Get-OpensshService {
    $service = Get-Service -Name 'sshd' -ErrorAction SilentlyContinue
    if ($null -eq $service) { return [pscustomobject]@{ exists = $false; start = ''; running = $false } }
    $type = (Get-ProvisionRegistryValue $script:ServiceKey 'Start').data
    $start = if ($type -eq '2') {
        if ((Get-ProvisionRegistryValue $script:ServiceKey 'DelayedAutostart').data -eq '1') { 'delayed-auto' } else { 'auto' }
    } elseif ($type -eq '3') {
        'demand'
    } elseif ($type -eq '4') {
        'disabled'
    } else {
        Stop-Provision 1 "不認得 sshd 的啟動類型：$type"
    }
    return [pscustomobject]@{ exists = $true; start = $start; running = [string]$service.Status -eq 'Running' }
}

# 經由服務管理員設定；直接寫登錄要到重開機才生效
function Set-OpensshServiceStart {
    param([string]$Start)
    $null = Invoke-ProvisionCommand 'sc.exe' @('config', 'sshd', 'start=', $Start)
}

function Start-OpensshService {
    Start-Service -Name 'sshd' -ErrorAction Stop
    (Get-Service -Name 'sshd' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(60))
}

function Stop-OpensshService {
    Stop-Service -Name 'sshd' -Force -ErrorAction Stop
    (Get-Service -Name 'sshd' -ErrorAction Stop).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
}

function Restore-OpensshService {
    param([object]$Wanted)
    $now = Get-OpensshService
    if ($Wanted.running -and -not $now.running) {
        # 停用的服務不能啟動；先改成手動，啟動後再設回原本的類型
        if ($now.start -eq 'disabled') { Set-OpensshServiceStart 'demand' }
        Start-OpensshService
    }
    if ((Get-OpensshService).start -ne $Wanted.start) { Set-OpensshServiceStart $Wanted.start }
    if (-not $Wanted.running -and $now.running) { Stop-OpensshService }
}

# ---- 防火牆規則 ----

# 不用 -Name 查詢：找不到與防火牆服務無法使用都是錯誤，不能都當成「沒有規則」
function Find-OpensshRule {
    Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object { $_.Name -eq $script:RuleName }
}

# enabled 與 profiles 可以設回；other 列出其他與本專案的規則不同的地方
function Get-OpensshRule {
    $rules = @(Find-OpensshRule)
    if ($rules.Count -eq 0) { return [pscustomobject]@{ exists = $false; enabled = $false; profiles = ''; other = @() } }
    $rule = $rules[0]
    $port = $rule | Get-NetFirewallPortFilter -ErrorAction Stop
    $address = $rule | Get-NetFirewallAddressFilter -ErrorAction Stop
    $application = $rule | Get-NetFirewallApplicationFilter -ErrorAction Stop
    $service = $rule | Get-NetFirewallServiceFilter -ErrorAction Stop
    $interface = $rule | Get-NetFirewallInterfaceTypeFilter -ErrorAction Stop
    $security = $rule | Get-NetFirewallSecurityFilter -ErrorAction Stop
    $checks = @(
        , @('Direction', $rule.Direction, 'Inbound')
        , @('Action', $rule.Action, 'Allow')
        , @('Protocol', $port.Protocol, 'TCP')
        , @('LocalPort', $port.LocalPort, '22')
        , @('RemotePort', $port.RemotePort, 'Any')
        , @('LocalAddress', $address.LocalAddress, 'Any')
        , @('RemoteAddress', $address.RemoteAddress, 'Any')
        , @('Program', $application.Program, 'Any')
        , @('Service', $service.Service, 'Any')
        , @('InterfaceType', $interface.InterfaceType, 'Any')
        , @('Authentication', $security.Authentication, 'NotRequired')
    )
    $other = @($checks | Where-Object { (@($_[1]) -join ',') -ne $_[2] } | ForEach-Object { $_[0] })
    return [pscustomobject]@{
        exists = $true; enabled = [string]$rule.Enabled -eq 'True'; profiles = [string]$rule.Profile; other = $other
    }
}

function Remove-OpensshRule {
    Find-OpensshRule | Remove-NetFirewallRule -ErrorAction Stop
}

function Set-OpensshRule {
    param([bool]$Enabled, [string]$Profiles)
    $now = Get-OpensshRule
    $values = @{ Enabled = [string]$Enabled; Profile = @($Profiles -split ',\s*'); ErrorAction = 'Stop' }
    if ($now.exists -and $now.other.Count -eq 0) {
        if ($now.enabled -ne $Enabled -or $now.profiles -ne $Profiles) {
            Find-OpensshRule | Set-NetFirewallRule @values
        }
        return
    }
    if ($now.exists) { Remove-OpensshRule }
    $null = New-NetFirewallRule -PolicyStore PersistentStore -Name $script:RuleName `
        -DisplayName 'provision OpenSSH (TCP 22)' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 22 @values
}

# ---- 以排程工作還原 ----

# 還原行程的輸出沒有人看得到，所以同時留給前景轉印
function Write-OpensshNote {
    param([string]$Text)
    Write-ProvisionLine $Text
    if ($env:PROVISION_DIRECT_RESTORE -ceq '1' -and $env:PROVISION_RESULT_FILE) {
        [IO.File]::AppendAllText("${env:PROVISION_RESULT_FILE}.notes", "$Text`n", $ProvisionUtf8)
    }
}

function Get-OpensshTask {
    Get-ScheduledTask -TaskPath '\' -TaskName $script:TaskName -ErrorAction SilentlyContinue
}

# 工作有兩個依序執行的動作：還原、清理。清理不依賴前景，連線中斷後仍會執行。
# 有結果檔時最多等前景 60 秒讀取並刪除目錄，之後自行刪除，最後註銷工作。
# 重開機或超過時限而沒有執行清理時，工作沒有觸發程序，不會再執行；下次還原會先移除它
function New-OpensshCleanupAction {
    param([object]$Job)
    $command = @(
        "`$directory = '$($Job.Directory.Replace("'", "''"))'"
        "`$result = '$($Job.ResultFile.Replace("'", "''"))'"
        'for ($i = 0; $i -lt 60 -and [IO.File]::Exists($result); $i++) { Start-Sleep -Seconds 1 }'
        'try { if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory, $true) } }'
        "finally { Unregister-ScheduledTask -TaskPath '\' -TaskName '$script:TaskName' -Confirm:`$false }"
    ) -join "`n"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    return New-ScheduledTaskAction -Execute $Job.Execute `
        -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
}

function Start-OpensshRestoreTask {
    param([object]$Job)
    $actions = @(
        New-ScheduledTaskAction -Execute $Job.Execute -Argument $Job.Arguments
        New-OpensshCleanupAction $Job
    )
    $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::FromMinutes($script:TaskMinutes)) -MultipleInstances IgnoreNew
    $null = Register-ScheduledTask -TaskPath '\' -TaskName $script:TaskName -Action $actions -Principal $principal `
        -Settings $settings -ErrorAction Stop
    Start-ScheduledTask -TaskPath '\' -TaskName $script:TaskName -ErrorAction Stop
}

function Wait-OpensshRestoreTask {
    param([object]$Job)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $idle = 0
    while (-not [IO.File]::Exists($Job.ResultFile)) {
        # 剛啟動時狀態可能還不是 Running，所以連續 10 次才算已結束
        $task = Get-OpensshTask
        $active = $null -ne $task -and @('Running', 'Queued') -contains [string]$task.State
        $idle = if ($active) { 0 } else { $idle + 1 }
        if ($idle -ge 10) { Stop-Provision 1 "排程工作 $script:TaskName 已結束，但沒有回報結果；可以再次還原" }
        if ($watch.Elapsed.TotalMinutes -ge $script:WaitMinutes) {
            Stop-Provision 1 "等待 $script:WaitMinutes 分鐘仍沒有結果；排程工作 $script:TaskName 可能還在執行，請稍後再次還原以確認"
        }
        Start-Sleep -Seconds 1
    }
}

function Clear-OpensshReadOnly {
    param([string]$Directory)
    if (-not [IO.Directory]::Exists($Directory)) { return }
    foreach ($file in [IO.Directory]::GetFiles($Directory)) { [IO.File]::SetAttributes($file, 'Normal') }
}

function Invoke-OpensshRestoreTask {
    param([object]$Run)
    $task = Get-OpensshTask
    if ($null -ne $task) {
        if (@('Running', 'Queued') -contains [string]$task.State) {
            Stop-Provision 1 "另一個還原正在執行（排程工作 $script:TaskName），請稍後再試"
        }
        $task | Unregister-ScheduledTask -Confirm:$false -ErrorAction Stop
    }
    # 上次留下的目錄與這次的複本都可能有唯讀的檔案（由光碟等唯讀來源複製而來），不清除就無法刪除
    Clear-OpensshReadOnly (Join-Path (Get-ProvisionStateDirectory) "$($Run.Name).restore")
    $job = New-ProvisionRestoreJob $Run
    Clear-OpensshReadOnly $job.Directory
    try {
        Start-OpensshRestoreTask $job
    } catch {
        $reason = Get-ProvisionErrorText $_.Exception
        Get-OpensshTask | Unregister-ScheduledTask -Confirm:$false -ErrorAction SilentlyContinue
        [IO.Directory]::Delete($job.Directory, $true)
        Stop-Provision 1 "無法以排程工作還原：$reason"
    }
    Write-ProvisionLine '還原由排程工作執行；經由 SSH 執行時連線可能中斷，還原仍會完成'
    Wait-OpensshRestoreTask $job

    $outcome = Read-ProvisionResult $job.ResultFile
    $notes = "$($job.ResultFile).notes"
    if ([IO.File]::Exists($notes)) {
        foreach ($line in [IO.File]::ReadAllLines($notes, $ProvisionUtf8)) { Write-ProvisionLine $line }
    }
    try {
        [IO.Directory]::Delete($job.Directory, $true)
    } catch {
        Write-ProvisionWarning "無法刪除 $($job.Directory)，由排程工作清理"
    }
    # 清理動作發現結果檔消失後就會註銷工作
    for ($i = 0; $i -lt 90 -and $null -ne (Get-OpensshTask); $i++) { Start-Sleep -Seconds 1 }
    if ($null -ne (Get-OpensshTask)) { Write-ProvisionWarning "排程工作 $script:TaskName 還沒有刪除；它不會自行再執行" }
    if ($null -eq $outcome) { Stop-Provision 1 '還原的結果檔內容不正確' }

    $data = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'ssh'
    if ($outcome.result -ceq '成功' -and [IO.Directory]::Exists($data)) {
        Write-ProvisionLine "保留 $data；裡面可能有使用者放入的金鑰與設定，不需要時請自行刪除"
    }
    return $outcome
}

Invoke-ProvisionItem -Name 'openssh' -Action $Action -Version $Version `
    -ReadOriginal {
        $rule = Get-OpensshRule
        [ordered]@{
            installed = @(Get-OpensshCapability | Where-Object { Test-OpensshPresent $_.state } | ForEach-Object { $_.name })
            service   = Get-OpensshService
            rule      = [ordered]@{ exists = $rule.exists; enabled = $rule.enabled; profiles = $rule.profiles }
        }
    } `
    -TestApplied {
        foreach ($capability in @(Get-OpensshCapability)) {
            if ($capability.state -ne 'Installed') { "$($capability.name) 的狀態是 $($capability.state)" }
        }
        $service = Get-OpensshService
        if (-not $service.exists) {
            'sshd 服務不存在'
        } else {
            # 延遲的自動啟動也是自動啟動，保留使用者的選擇
            if (@('auto', 'delayed-auto') -notcontains $service.start) { "sshd 的啟動類型是 $($service.start)" }
            if (-not $service.running) { 'sshd 沒有執行' }
        }
        $rule = Get-OpensshRule
        if (-not $rule.exists) {
            "沒有防火牆規則 $script:RuleName"
        } elseif (-not $rule.enabled -or $rule.profiles -ne 'Any' -or $rule.other.Count -gt 0) {
            "防火牆規則 $script:RuleName 的內容不符"
        }
    } `
    -Prepare {
        # 第一次套用前就有同名規則時，只有能完整設回的才接手；套用後才被改動的規則則直接修正
        $rule = Get-OpensshRule
        if ($rule.other.Count -gt 0 -and -not (Read-ProvisionState).Active) {
            Stop-Provision 1 "已有同名的防火牆規則 $script:RuleName，而且 $($rule.other -join '、') 不同，無法在還原時設回；請先檢查並移除它"
        }
    } `
    -Apply {
        param($original, $prepared)
        # 先安裝能力：失敗時服務與防火牆都還沒有改動
        foreach ($capability in @(Get-OpensshCapability)) {
            if (-not (Test-OpensshPresent $capability.state)) { Install-OpensshCapability $capability.name $original }
        }
        $pending = @(Get-OpensshCapability | Where-Object { $_.state -eq 'InstallPending' } | ForEach-Object { $_.name })
        if ($pending.Count -gt 0) {
            Stop-Provision 1 "$($pending -join '、') 的狀態是 InstallPending，Windows 要重開機才會完成安裝；重開機後請再套用一次"
        }
        $service = Get-OpensshService
        if (-not $service.exists) { Stop-Provision 1 '安裝後沒有 sshd 服務' }
        if (@('auto', 'delayed-auto') -notcontains $service.start) { Set-OpensshServiceStart 'auto' }
        if (-not $service.running) { Start-OpensshService }
        Set-OpensshRule $true 'Any'
    } `
    -Restore {
        param($original, $isDefault)
        if ($original.rule.exists) {
            Set-OpensshRule $original.rule.enabled $original.rule.profiles
        } else {
            Remove-OpensshRule
        }
        $installed = @(Get-ProvisionInstalled)
        $service = Get-OpensshService
        if (@($installed -like 'OpenSSH.Server~*').Count -gt 0) {
            # 之後會移除，只要先停止
            if ($service.running) { Stop-OpensshService }
        } elseif ($original.service.exists -and $service.exists) {
            Restore-OpensshService $original.service
        } elseif ($original.service.exists) {
            Write-OpensshNote 'sshd 在套用後已被移除，略過它的啟動類型與執行狀態'
        } elseif ($service.exists) {
            Write-OpensshNote '無法確定 OpenSSH Server 由本專案安裝，保留它與目前的服務狀態'
        }
        foreach ($name in $installed) {
            if (Test-OpensshPresent (Get-OpensshCapabilityState $name)) {
                $null = Remove-WindowsCapability -Online -Name $name -ErrorAction Stop
            }
            if ((Get-OpensshCapabilityState $name) -eq 'UninstallPending') {
                Write-OpensshNote "$name 的狀態是 UninstallPending，Windows 會在下次重開機時完成移除"
            }
        }
    } `
    -TestRestored {
        param($original, $isDefault)
        $rule = Get-OpensshRule
        $wanted = $original.rule
        if ($rule.exists -ne $wanted.exists) {
            "防火牆規則 $script:RuleName 是否存在與原值不同"
        } elseif ($rule.exists -and ($rule.enabled -ne $wanted.enabled -or $rule.profiles -ne $wanted.profiles -or $rule.other.Count -gt 0)) {
            "防火牆規則 $script:RuleName 的內容與原值不同"
        }
        $installed = @(Get-ProvisionInstalled)
        # UninstallPending 已排定移除，Staged 只留下安裝來源，兩者都算已移除；是否會出現這些狀態待實機確認
        foreach ($name in $installed) {
            if (Test-OpensshPresent (Get-OpensshCapabilityState $name)) { "$name 還沒有移除" }
        }
        $service = Get-OpensshService
        $ownServer = @($installed -like 'OpenSSH.Server~*').Count -gt 0
        if (-not $ownServer -and $original.service.exists -and $service.exists) {
            if ($service.start -ne $original.service.start) { 'sshd 的啟動類型與原值不同' }
            if ($service.running -ne $original.service.running) { 'sshd 的執行狀態與原值不同' }
        }
    } `
    -GetDefault {
        param($platform)
        if ($script:OpensshDefaults.ContainsKey($platform)) { $script:OpensshDefaults[$platform] }
    } `
    -RestoreRunner {
        param($run)
        Invoke-OpensshRestoreTask $run
    }
