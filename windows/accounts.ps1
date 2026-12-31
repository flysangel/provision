# provision:summary 建立可遠端登入的帳號
# provision:reboot no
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
# provision:remote-desktop begin
# provision 的遠端桌面共用函式。原稿是 windows/lib/remote-desktop.ps1，由 tools embed 寫入 accounts、termwrap、rds-host 與
# remote-desktop-status 的共用區段之後；不要在各腳本內修改。只定義函式與常數，載入時不輸出、不改動系統。
# 使用共用區段的函式，所以也只能在 Invoke-ProvisionItem 的 scriptblock 或 Invoke-ProvisionMain 內呼叫。
#
# == 開啟遠端桌面 ==（<項目> 是 accounts、termwrap 或 rds-host；<快照> 來自 Get-ProvisionRemoteDesktopOriginal）
# Get-ProvisionRemoteDesktopPort                      遠端桌面設定的 TCP 埠（整數）
# Test-ProvisionRemoteDesktopDenied                   群組原則禁止遠端桌面時為 $true
# Assert-ProvisionRemoteDesktopAllowed                群組原則禁止時以 1 停止；不改政策。在改動前呼叫，例如 Prepare
# Get-ProvisionRemoteDesktopOriginal                  fDenyTSConnections 的登錄快照，放入 ReadOriginal
# Enable-ProvisionRemoteDesktop <項目>                開啟遠端桌面、啟動服務，建立或修正規則 provision-rdp-<項目>；不改 NLA
# Get-ProvisionRemoteDesktopUnmet <項目>              每個未達成處輸出一個字串，達成時不輸出
# Restore-ProvisionRemoteDesktop <項目> <快照>        只刪除自己的規則；套用前是關閉的才設回，套用前就開啟的不改動
# Get-ProvisionRemoteDesktopRestoreUnmet <項目> <快照>  每個不符處輸出一個字串
#
# == 讀取狀態 ==（不改動系統；除了下面註明的情形，讀取失敗時丟出例外）
# Get-ProvisionTermWrapDirectory                      TermWrap 的目錄
# Test-ProvisionTermWrapConfigured                    ServiceDll 指向我們的 TermWrap.dll 時為 $true
# Test-ProvisionRemoteDesktopListening                本機正在接聽遠端桌面的埠時為 $true
# Get-ProvisionTermWrapState                          回傳物件：
#   Installed   布林；ServiceDll 指向我們的 TermWrap.dll，或目錄內有檔案
#   Configured  布林；ServiceDll 指向我們的 TermWrap.dll。已生效但不是 $true 時，服務重新啟動後會失效
#   Files       完整、遺失、內容不符、沒有安裝
#   BadFiles    造成「遺失」或「內容不符」的檔名陣列；兩者都有時 Files 是「遺失」，只列出遺失的
#   Active      是、否、無法確認；檢查生效時的任何失敗都是「無法確認」，MUST NOT 當成生效
#   Reason      Active 不是「是」時的原因
#   服務剛啟動時可能還沒有接聽，要等待的呼叫端自行重複讀取。
# Get-ProvisionWindowsFeature [名稱...]               只用於 Windows Server；Get-WindowsFeature 的結果，暫時失敗時重試
# Get-ProvisionSessionHostState                       只用於 Windows Server，回傳物件：
#   Role              是、否、等待重開機（安裝或移除都算）
#   LicensingMode     每裝置、每使用者、沒有設定
#   LicenseServers    字串陣列
#   MultipleSessions  允許、不允許
#   角色已生效時，前兩項授權設定是服務實際使用的值；還沒有生效時是政策機碼的值。

$ProvisionTerminalServerKey = 'HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server'
$ProvisionTerminalPolicyKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$ProvisionTermServiceKey = 'HKLM\SYSTEM\CurrentControlSet\Services\TermService'

# TermWrap 的固定值（data-model.md）；換版本時全部一起更新
$ProvisionTermWrapUrl = 'https://github.com/llccd/TermWrap/releases/download/v0.7/TermWrap-0.7.zip'
$ProvisionTermWrapSize = 482835
$ProvisionTermWrapSha256 = '096cc075e4d2ebbf2587f19d5e9a3003181e1d3ae44c514e0532ba222f82afc4'
# zip 內的 x64/<檔名>
$ProvisionTermWrapFiles = [ordered]@{
    'TermWrap.dll' = @{ Size = 16896; Sha256 = '0d213d44a0fe0e6d174d81d7d986c29d306466f460e429b1b946d994f562a2d4' }
    'Zydis.dll'    = @{ Size = 635904; Sha256 = 'afbdbaf38b8f2789731ab83700b1f4f0095056c3f073288cfe773a103ddbdf81' }
}
# v0.7 的 DefPolicyPatch 寫入的位元組（十六進位）；共三組，第一組有兩種暫存器。符合任一個即可
$ProvisionTermWrapPatches = @(
    'B8 00 01 00 00 89 81 38 06 00 00 90'
    'B8 00 01 00 00 89 87 38 06 00 00 90'
    'BF 00 01 00 00 89 B9 38 06 00 00 90 90 90'
    'C7 87 38 06 00 00 00 01 00 00 EB'
)

# 只讀取其他行程的記憶體。PowerShell 5.1 的編譯器只支援 C# 5
$ProvisionServiceMemorySource = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

public static class ProvisionServiceMemory
{
    public const int PatchMissing = 0;
    public const int PatchFound = 1;
    public const int ModuleMissing = 2;
    public const int ImageDiffers = 3;

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    private struct TokenPrivilege
    {
        public uint Count;
        public long Luid;
        public uint Attributes;
    }

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, uint processId);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool ReadProcessMemory(IntPtr process, IntPtr address, [Out] byte[] buffer, IntPtr size, out IntPtr read);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool LookupPrivilegeValue(string system, string name, out long luid);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool AdjustTokenPrivileges(IntPtr token, bool disableAll, ref TokenPrivilege state, uint length, IntPtr previous, IntPtr returned);

    [DllImport("psapi.dll", SetLastError = true)]
    private static extern bool EnumProcessModulesEx(IntPtr process, [Out] IntPtr[] modules, uint size, out uint needed, uint filter);

    [DllImport("psapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetModuleFileNameEx(IntPtr process, IntPtr module, StringBuilder name, uint size);

    private static void EnableDebugPrivilege()
    {
        IntPtr token;
        // TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY
        if (!OpenProcessToken(GetCurrentProcess(), 0x28, out token)) throw new Win32Exception();
        try
        {
            TokenPrivilege state = new TokenPrivilege();
            state.Count = 1;
            state.Attributes = 2;
            if (!LookupPrivilegeValue(null, "SeDebugPrivilege", out state.Luid)) throw new Win32Exception();
            bool done = AdjustTokenPrivileges(token, false, ref state, 0, IntPtr.Zero, IntPtr.Zero);
            // ERROR_NOT_ALL_ASSIGNED is reported even though the call succeeds
            int error = Marshal.GetLastWin32Error();
            if (!done || error != 0) throw new Win32Exception(error);
        }
        finally
        {
            CloseHandle(token);
        }
    }

    private static IntPtr Open(int processId)
    {
        EnableDebugPrivilege();
        // PROCESS_QUERY_INFORMATION | PROCESS_VM_READ
        IntPtr process = OpenProcess(0x410, false, (uint)processId);
        if (process == IntPtr.Zero) throw new Win32Exception();
        return process;
    }

    private static List<IntPtr> GetModules(IntPtr process)
    {
        IntPtr[] modules = new IntPtr[1024];
        while (true)
        {
            uint size = (uint)(modules.Length * IntPtr.Size);
            uint needed;
            // LIST_MODULES_64BIT
            if (!EnumProcessModulesEx(process, modules, size, out needed, 2)) throw new Win32Exception();
            int count = (int)(needed / (uint)IntPtr.Size);
            if (count <= modules.Length)
            {
                List<IntPtr> result = new List<IntPtr>();
                for (int i = 0; i < count; i++) result.Add(modules[i]);
                return result;
            }
            modules = new IntPtr[count + 64];
        }
    }

    private static string GetPath(IntPtr process, IntPtr module)
    {
        StringBuilder name = new StringBuilder(32768);
        if (GetModuleFileNameEx(process, module, name, (uint)name.Capacity) == 0) throw new Win32Exception();
        string path = name.ToString();
        return path.StartsWith(@"\\?\", StringComparison.Ordinal) ? path.Substring(4) : path;
    }

    private static byte[] Read(IntPtr process, long address, int length)
    {
        byte[] buffer = new byte[length];
        IntPtr read;
        if (!ReadProcessMemory(process, new IntPtr(address), buffer, new IntPtr(length), out read)) throw new Win32Exception();
        if (read.ToInt64() != length) throw new IOException("Incomplete memory read");
        return buffer;
    }

    private static byte[] ParseHex(string text)
    {
        string[] parts = text.Split(' ');
        byte[] bytes = new byte[parts.Length];
        for (int i = 0; i < parts.Length; i++) bytes[i] = Convert.ToByte(parts[i], 16);
        return bytes;
    }

    private static bool Matches(byte[] data, int offset, byte[] pattern)
    {
        if (offset + pattern.Length > data.Length) return false;
        for (int i = 0; i < pattern.Length; i++)
        {
            if (data[offset + i] != pattern[i]) return false;
        }
        return true;
    }

    public static string[] GetModulePaths(int processId)
    {
        IntPtr process = Open(processId);
        try
        {
            List<string> paths = new List<string>();
            foreach (IntPtr module in GetModules(process)) paths.Add(GetPath(process, module));
            return paths.ToArray();
        }
        finally
        {
            CloseHandle(process);
        }
    }

    // Looks for a pattern in the executable sections of the loaded module, at a place where the file on disk differs
    public static int FindPatch(int processId, string filePath, string[] patterns)
    {
        List<byte[]> wanted = new List<byte[]>();
        foreach (string pattern in patterns) wanted.Add(ParseHex(pattern));
        byte[] file = File.ReadAllBytes(filePath);
        IntPtr process = Open(processId);
        try
        {
            long module = 0;
            foreach (IntPtr candidate in GetModules(process))
            {
                string name = Path.GetFileName(GetPath(process, candidate));
                if (String.Equals(name, Path.GetFileName(filePath), StringComparison.OrdinalIgnoreCase))
                {
                    module = candidate.ToInt64();
                    break;
                }
            }
            if (module == 0) return ModuleMissing;

            int header = BitConverter.ToInt32(file, 0x3C);
            byte[] memoryHeader = Read(process, module, 4096);
            if (BitConverter.ToInt32(memoryHeader, 0x3C) != header) return ImageDiffers;
            // TimeDateStamp, SizeOfImage, CheckSum
            foreach (int field in new int[] { 8, 80, 88 })
            {
                if (BitConverter.ToUInt32(file, header + field) != BitConverter.ToUInt32(memoryHeader, header + field)) return ImageDiffers;
            }

            int count = BitConverter.ToUInt16(file, header + 6);
            int table = header + 24 + BitConverter.ToUInt16(file, header + 20);
            for (int index = 0; index < count; index++)
            {
                int section = table + index * 40;
                int virtualSize = BitConverter.ToInt32(file, section + 8);
                int virtualAddress = BitConverter.ToInt32(file, section + 12);
                int rawSize = BitConverter.ToInt32(file, section + 16);
                int rawPointer = BitConverter.ToInt32(file, section + 20);
                // IMAGE_SCN_MEM_EXECUTE
                if ((BitConverter.ToUInt32(file, section + 36) & 0x20000000) == 0 || virtualSize <= 0) continue;
                byte[] memory = Read(process, module + virtualAddress, virtualSize);
                for (int offset = 0; offset < memory.Length; offset++)
                {
                    foreach (byte[] pattern in wanted)
                    {
                        if (!Matches(memory, offset, pattern)) continue;
                        for (int i = 0; i < pattern.Length; i++)
                        {
                            // Beyond the raw data the loader fills zeros
                            byte original = offset + i < rawSize ? file[rawPointer + offset + i] : (byte)0;
                            if (original != pattern[i]) return PatchFound;
                        }
                    }
                }
            }
            return PatchMissing;
        }
        finally
        {
            CloseHandle(process);
        }
    }
}
'@

# ---- 開啟遠端桌面 ----

function Get-ProvisionRemoteDesktopPort {
    $value = Get-ProvisionRegistryValue "$ProvisionTerminalServerKey\WinStations\RDP-Tcp" 'PortNumber'
    if (-not $value.exists -or $value.kind -ne 'DWord') { Stop-Provision 1 '無法讀取遠端桌面的埠' }
    return [int]$value.data
}

function Test-ProvisionRemoteDesktopDenied {
    $policy = Get-ProvisionRegistryValue $ProvisionTerminalPolicyKey 'fDenyTSConnections'
    return $policy.exists -and [string]$policy.data -eq '1'
}

function Assert-ProvisionRemoteDesktopAllowed {
    if (Test-ProvisionRemoteDesktopDenied) {
        Stop-Provision 1 '群組原則禁止遠端桌面（fDenyTSConnections 為 1）；本專案不改寫政策，請先由管理者調整群組原則'
    }
}

function Get-ProvisionRemoteDesktopOriginal {
    return Get-ProvisionRegistryValue $ProvisionTerminalServerKey 'fDenyTSConnections'
}

# 快照是 0 時才是開啟；沒有這個值時視為關閉
function Test-ProvisionRemoteDesktopOpen {
    param([object]$Snapshot)
    return $Snapshot.exists -and $Snapshot.kind -eq 'DWord' -and [string]$Snapshot.data -eq '0'
}

function Test-ProvisionTermServiceRunning {
    return [string](Get-Service -Name 'TermService' -ErrorAction Stop).Status -eq 'Running'
}

function Start-ProvisionTermService {
    if (Test-ProvisionTermServiceRunning) { return }
    if ((Get-ProvisionRegistryValue $ProvisionTermServiceKey 'Start').data -eq '4') {
        # 停用的服務不能啟動；經由服務管理員設定才會立即生效
        $null = Invoke-ProvisionCommand 'sc.exe' @('config', 'TermService', 'start=', 'demand')
        Write-ProvisionWarning '遠端桌面服務（TermService）原本是停用，已改為手動；還原時不會改回停用'
    }
    Start-Service -Name 'TermService' -ErrorAction Stop
    (Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(60))
}

function Get-ProvisionRemoteDesktopRuleName {
    param([string]$Item)
    if ($Item -cnotmatch '\A[a-z0-9][a-z0-9-]*\z') { throw '項目名稱不正確' }
    return "provision-rdp-$Item"
}

# 不用 -Name 查詢：找不到與防火牆服務無法使用都是錯誤，不能都當成「沒有規則」
function Find-ProvisionRemoteDesktopRule {
    param([string]$Item)
    $name = Get-ProvisionRemoteDesktopRuleName $Item
    Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object { $_.Name -eq $name }
}

# 輸出規則中不符的欄位；沒有規則時輸出「不存在」，正確時不輸出
function Get-ProvisionRemoteDesktopRuleUnmet {
    param([string]$Item)
    $rules = @(Find-ProvisionRemoteDesktopRule $Item)
    if ($rules.Count -eq 0) { return '不存在' }
    $rule = $rules[0]
    $port = $rule | Get-NetFirewallPortFilter -ErrorAction Stop
    $address = $rule | Get-NetFirewallAddressFilter -ErrorAction Stop
    $application = $rule | Get-NetFirewallApplicationFilter -ErrorAction Stop
    $service = $rule | Get-NetFirewallServiceFilter -ErrorAction Stop
    $interface = $rule | Get-NetFirewallInterfaceTypeFilter -ErrorAction Stop
    $security = $rule | Get-NetFirewallSecurityFilter -ErrorAction Stop
    $checks = @(
        , @('Enabled', $rule.Enabled, 'True')
        , @('Profile', $rule.Profile, 'Any')
        , @('Direction', $rule.Direction, 'Inbound')
        , @('Action', $rule.Action, 'Allow')
        , @('Protocol', $port.Protocol, 'TCP')
        , @('LocalPort', $port.LocalPort, [string](Get-ProvisionRemoteDesktopPort))
        , @('RemotePort', $port.RemotePort, 'Any')
        , @('LocalAddress', $address.LocalAddress, 'Any')
        , @('RemoteAddress', $address.RemoteAddress, 'Any')
        , @('Program', $application.Program, 'Any')
        , @('Service', $service.Service, 'Any')
        , @('InterfaceType', $interface.InterfaceType, 'Any')
        , @('Authentication', $security.Authentication, 'NotRequired')
    )
    $checks | Where-Object { (@($_[1]) -join ',') -ne $_[2] } | ForEach-Object { $_[0] }
}

function Remove-ProvisionRemoteDesktopRule {
    param([string]$Item)
    Find-ProvisionRemoteDesktopRule $Item | Remove-NetFirewallRule -ErrorAction Stop
}

# 實測（Windows Server 2025）：移除 RDS-RD-Server 時 Windows 寫入 fDenyTSConnectionsBackup=0，重開機時據此開啟遠端桌面。
# 微軟文件沒有說明這個值；存在而與目前的設定不同時改成相同，重開機後才會維持目前的設定（research.md R9）
function Test-ProvisionRemoteDesktopBackupStale {
    $backup = Get-ProvisionRegistryValue $ProvisionTerminalServerKey 'fDenyTSConnectionsBackup'
    $now = Get-ProvisionRemoteDesktopOriginal
    return $backup.exists -and $now.exists -and $now.kind -eq 'DWord' -and [string]$backup.data -ne [string]$now.data
}

function Sync-ProvisionRemoteDesktopBackup {
    if (-not (Test-ProvisionRemoteDesktopBackupStale)) { return }
    $now = Get-ProvisionRemoteDesktopOriginal
    Set-ProvisionRegistryValue $ProvisionTerminalServerKey 'fDenyTSConnectionsBackup' 'DWord' $now.data
}

function Enable-ProvisionRemoteDesktop {
    param([string]$Item)
    $name = Get-ProvisionRemoteDesktopRuleName $Item
    Assert-ProvisionRemoteDesktopAllowed
    if (-not (Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal))) {
        Set-ProvisionRegistryValue $ProvisionTerminalServerKey 'fDenyTSConnections' 'DWord' 0
    }
    Sync-ProvisionRemoteDesktopBackup
    Start-ProvisionTermService
    if (@(Get-ProvisionRemoteDesktopRuleUnmet $Item).Count -gt 0) {
        # 這個名稱只由本專案使用，內容不符時重建
        Remove-ProvisionRemoteDesktopRule $Item
        $port = Get-ProvisionRemoteDesktopPort
        $null = New-NetFirewallRule -PolicyStore PersistentStore -Name $name -DisplayName "provision RDP $Item (TCP $port)" `
            -Enabled True -Profile Any -Direction Inbound -Action Allow -Protocol TCP -LocalPort $port -ErrorAction Stop
    }
}

function Get-ProvisionRemoteDesktopUnmet {
    param([string]$Item)
    if (Test-ProvisionRemoteDesktopDenied) { '群組原則禁止遠端桌面' }
    if (-not (Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal))) { 'fDenyTSConnections 不是 0' }
    if (-not (Test-ProvisionTermServiceRunning)) { '遠端桌面服務沒有執行' }
    $rule = @(Get-ProvisionRemoteDesktopRuleUnmet $Item)
    if ($rule.Count -gt 0) { "防火牆規則 $(Get-ProvisionRemoteDesktopRuleName $Item) 不符：$($rule -join '、')" }
}

# 套用前就開啟時不改動：accounts 可能已先還原並關閉遠端桌面，設回 0 會再次開啟（research.md R5）
function Restore-ProvisionRemoteDesktop {
    param([string]$Item, [object]$Original)
    Remove-ProvisionRemoteDesktopRule $Item
    if (-not (Test-ProvisionRemoteDesktopOpen $Original)) { Restore-ProvisionRegistryValue $Original }
    Sync-ProvisionRemoteDesktopBackup
}

function Get-ProvisionRemoteDesktopRestoreUnmet {
    param([string]$Item, [object]$Original)
    if (@(Find-ProvisionRemoteDesktopRule $Item).Count -gt 0) {
        "防火牆規則 $(Get-ProvisionRemoteDesktopRuleName $Item) 還沒有刪除"
    }
    if (-not (Test-ProvisionRemoteDesktopOpen $Original) -and -not (Test-ProvisionRegistryValue $Original)) {
        'fDenyTSConnections 與原值不同'
    }
    if (Test-ProvisionRemoteDesktopBackupStale) { 'fDenyTSConnectionsBackup 與目前的設定不同，重開機後會改變遠端桌面的設定' }
}

# 只確認本機有行程接聽這個埠，不確認是哪一個行程
function Test-ProvisionRemoteDesktopListening {
    $port = Get-ProvisionRemoteDesktopPort
    $listeners = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    return @($listeners | Where-Object { $_.Port -eq $port }).Count -gt 0
}

# ---- TermWrap 的狀態 ----

function Get-ProvisionTermWrapDirectory {
    # 不使用環境變數的值，它可由呼叫者改變
    return Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap'
}

function Test-ProvisionTermWrapConfigured {
    $value = Get-ProvisionRegistryValue "$ProvisionTermServiceKey\Parameters" 'ServiceDll'
    if (-not $value.exists) { return $false }
    $path = [Environment]::ExpandEnvironmentVariables([string]$value.data)
    return Test-ProvisionSamePath $path (Join-Path (Get-ProvisionTermWrapDirectory) 'TermWrap.dll')
}

function Initialize-ProvisionServiceMemory {
    if ($null -ne ('ProvisionServiceMemory' -as [type])) { return }
    # 編譯時的暫存檔放在受保護的目錄；使用者自己的暫存目錄可由未提升權限的程式更換內容
    $temp = Get-ProvisionTemp
    $saved = @{ TEMP = $env:TEMP; TMP = $env:TMP }
    try {
        $env:TEMP = $temp
        $env:TMP = $temp
        Add-Type -TypeDefinition $ProvisionServiceMemorySource -ErrorAction Stop
    } finally {
        $env:TEMP = $saved.TEMP
        $env:TMP = $saved.TMP
    }
}

# 生效的三個條件（research.md R8）；呼叫前已確認檔案完整。輸出 Active 與 Reason。
# 實測（Windows 10 22H2、Windows 11 24H2）：SYSTEM 可以讀取這個服務的記憶體
function Get-ProvisionTermWrapActive {
    try {
        $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='TermService'" -ErrorAction Stop
        if ($null -eq $service -or $service.State -ne 'Running' -or $service.ProcessId -eq 0) {
            return [pscustomobject]@{ Active = '否'; Reason = '遠端桌面服務沒有執行' }
        }
        if (-not (Test-ProvisionRemoteDesktopListening)) {
            return [pscustomobject]@{ Active = '否'; Reason = '遠端桌面的埠沒有接聽' }
        }
        Initialize-ProvisionServiceMemory
        $processId = [int]$service.ProcessId
        $library = Join-Path (Get-ProvisionTermWrapDirectory) 'TermWrap.dll'
        $loaded = @([ProvisionServiceMemory]::GetModulePaths($processId) | Where-Object { Test-ProvisionSamePath $_ $library })
        if ($loaded.Count -eq 0) {
            return [pscustomobject]@{ Active = '否'; Reason = '服務沒有載入 TermWrap.dll，可能還沒有重新啟動服務' }
        }
        $system = Join-Path ([Environment]::SystemDirectory) 'termsrv.dll'
        $result = [ProvisionServiceMemory]::FindPatch($processId, $system, [string[]]$ProvisionTermWrapPatches)
    } catch {
        return [pscustomobject]@{ Active = '無法確認'; Reason = "無法檢查服務：$(Get-ProvisionErrorText $_.Exception)" }
    }
    if ($result -eq [ProvisionServiceMemory]::PatchFound) { return [pscustomobject]@{ Active = '是'; Reason = '' } }
    if ($result -eq [ProvisionServiceMemory]::PatchMissing) {
        return [pscustomobject]@{ Active = '否'; Reason = '服務的記憶體沒有 TermWrap 的修改，可能不支援目前的 Windows' }
    }
    if ($result -eq [ProvisionServiceMemory]::ModuleMissing) {
        return [pscustomobject]@{ Active = '否'; Reason = '服務沒有載入 termsrv.dll' }
    }
    return [pscustomobject]@{ Active = '無法確認'; Reason = '服務載入的 termsrv.dll 與磁碟上的版本不同，可能剛更新過 Windows' }
}

function Get-ProvisionTermWrapState {
    $directory = Get-ProvisionTermWrapDirectory
    $configured = Test-ProvisionTermWrapConfigured
    $present = [IO.Directory]::Exists($directory) -and @([IO.Directory]::GetFiles($directory)).Count -gt 0
    $state = [pscustomobject]@{
        Installed = $configured -or $present; Configured = $configured
        Files = '沒有安裝'; BadFiles = @(); Active = '否'; Reason = '沒有安裝'
    }
    if (-not $state.Installed) { return $state }

    $missing = @()
    $different = @()
    foreach ($name in $ProvisionTermWrapFiles.Keys) {
        $path = Join-Path $directory $name
        if (-not [IO.File]::Exists($path)) {
            $missing += $name
        } elseif ((Get-ProvisionFileHash $path) -cne $ProvisionTermWrapFiles[$name].Sha256) {
            $different += $name
        }
    }
    if ($missing.Count -gt 0) {
        $state.Files = '遺失'
        $state.BadFiles = $missing
        $state.Reason = 'TermWrap 的檔案遺失'
    } elseif ($different.Count -gt 0) {
        $state.Files = '內容不符'
        $state.BadFiles = $different
        $state.Reason = 'TermWrap 的檔案內容不符'
    } else {
        $state.Files = '完整'
        $active = Get-ProvisionTermWrapActive
        $state.Active = $active.Active
        $state.Reason = $active.Reason
    }
    return $state
}

# ---- 工作階段主機的狀態 ----

# 還沒有重開機時角色的狀態與實際的模式不同。實測：安裝後、重開機前 InstallState 已是 Installed
# 省略 Name 時是全部功能。剛開機時元件服務可能還不能使用（實測 Windows Server 2025：DISM 0xc0040009），所以重試
function Get-ProvisionWindowsFeature {
    param([string[]]$Name = @('*'))
    for ($attempt = 1; ; $attempt++) {
        try {
            return @(Get-WindowsFeature -Name $Name -ErrorAction Stop)
        } catch {
            if ($attempt -ge 6) { throw }
        }
        Start-Sleep -Seconds 10
    }
}

function Get-ProvisionSessionHostRole {
    param([bool]$IsApplicationServer)
    $features = @(Get-ProvisionWindowsFeature 'RDS-RD-Server')
    if ($features.Count -ne 1) { throw '無法讀取 RDS-RD-Server 的安裝狀態' }
    $install = [string]$features[0].InstallState
    if (@('InstallPending', 'UninstallPending') -contains $install) { return '等待重開機' }
    $installed = $install -eq 'Installed'
    if ($installed -ne $IsApplicationServer) { return '等待重開機' }
    if ($installed) { return '是' }
    return '否'
}

# 服務實際使用的授權伺服器。實測：沒有設定時 ReturnValue 是 0，清單是空的
function Get-ProvisionActiveLicenseServer {
    param([object]$Setting)
    $result = Invoke-CimMethod -InputObject $Setting -MethodName 'GetSpecifiedLicenseServerList' -ErrorAction Stop
    if ($result.ReturnValue -ne 0) { throw "無法讀取授權伺服器，代碼是 $($result.ReturnValue)" }
    $list = $result.PSObject.Properties['SpecifiedLSList']
    if ($null -ne $list) { $list.Value | Where-Object { $_ } | ForEach-Object { [string]$_ } }
}

# 政策機碼的授權伺服器。群組原則寫入的是以逗號分隔的字串；多字串也接受
function Get-ProvisionPolicyLicenseServer {
    $value = Get-ProvisionRegistryValue $ProvisionTerminalPolicyKey 'LicenseServers'
    if (-not $value.exists) { return }
    foreach ($line in @($value.data)) {
        ([string]$line).Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    }
}

function Get-ProvisionSessionHostState {
    $settings = @(Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName 'Win32_TerminalServiceSetting' -ErrorAction Stop)
    if ($settings.Count -ne 1) { throw '無法讀取遠端桌面服務的設定' }
    $setting = $settings[0]
    # 1 是應用程式模式，0 是只供管理的遠端桌面
    $isApplicationServer = [string]$setting.TerminalServerMode -eq '1'
    $role = Get-ProvisionSessionHostRole $isApplicationServer

    if ($isApplicationServer) {
        $mode = [string]$setting.LicensingType
        $servers = @(Get-ProvisionActiveLicenseServer $setting)
    } else {
        $mode = [string](Get-ProvisionRegistryValue $ProvisionTerminalPolicyKey 'LicensingMode').data
        $servers = @(Get-ProvisionPolicyLicenseServer)
    }
    $licensing = if ($mode -eq '2') { '每裝置' } elseif ($mode -eq '4') { '每使用者' } else { '沒有設定' }

    # 政策優先；兩處都沒有設定時，Windows 限制每個使用者一個工作階段
    $single = Get-ProvisionRegistryValue $ProvisionTerminalPolicyKey 'fSingleSessionPerUser'
    if (-not $single.exists) { $single = Get-ProvisionRegistryValue $ProvisionTerminalServerKey 'fSingleSessionPerUser' }
    $multiple = if ($single.exists -and [string]$single.data -eq '0') { '允許' } else { '不允許' }

    return [pscustomobject]@{
        Role = $role; LicensingMode = $licensing; LicenseServers = [string[]]$servers; MultipleSessions = $multiple
    }
}
# provision:remote-desktop end

# 帳號清單、密碼與提醒的規則見 specs/007-windows-accounts-rdp 的 data-model.md 與 contracts/scripts.md。
# 密碼只由環境變數讀入，MUST NOT 出現在命令列、輸出、例外訊息、清單與任何記錄；公開的預設值除外

# 公開的預設值，不是機密
$AccountsDefaultPassword = 'Provision-2026'
$AccountsAdminGroup = 'S-1-5-32-544'
$AccountsRemoteGroup = 'S-1-5-32-555'
$AccountsPasswordKey = 'HKLM\SOFTWARE\provision-password'
$AccountsCommandKey = 'HKLM\SOFTWARE\Microsoft\Command Processor'
$AccountsProfileKey = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'
$AccountsTask = 'provision-password-reminder'
# 不使用環境變數的值，它可由呼叫者改變。這個目錄與其他項目共用
$AccountsDirectory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision'
# 已量測記錄遺失時的預設值的系統（research.md「實測：原始值」）；四個系統都相同
$AccountsPlatforms = @('windows-server-2022', 'windows-server-2025', 'windows-10-22h2', 'windows-11-24h2')

# 這次執行的輸入；AccountsList 在全部檢查通過後才設定
$AccountsList = $null
$AccountsPasswords = @{}
# 這次已設定帶入密碼的帳號名稱
$AccountsPasswordDone = @{}

# 腳本與提醒的小程式都使用；只能用 C# 5，而且不能含單引號
$AccountsNative = @'
[DllImport("netapi32.dll")]
private static extern int NetUserModalsGet(IntPtr server, int level, out IntPtr buffer);

[DllImport("netapi32.dll", CharSet = CharSet.Unicode)]
private static extern int NetLocalGroupGetMembers(IntPtr server, string group, int level, out IntPtr buffer, int preferred, out int read, out int total, IntPtr resume);

[DllImport("netapi32.dll")]
private static extern int NetApiBufferFree(IntPtr buffer);

[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
private static extern bool LogonUser(string user, string domain, string password, int type, int provider, out IntPtr token);

[DllImport("kernel32.dll")]
private static extern bool CloseHandle(IntPtr handle);

private static int ReadModal(int level, int offset)
{
    IntPtr buffer;
    int code = NetUserModalsGet(IntPtr.Zero, level, out buffer);
    if (code != 0) throw new System.ComponentModel.Win32Exception(code);
    try { return Marshal.ReadInt32(buffer, offset); }
    finally { NetApiBufferFree(buffer); }
}

public static int GetMinimumPasswordLength() { return ReadModal(0, 0); }

// 0 means accounts are never locked out
public static int GetLockoutThreshold() { return ReadModal(3, 8); }

// Includes SIDs that no longer resolve to an account
public static string[] GetGroupMembers(string group)
{
    IntPtr buffer;
    int read;
    int total;
    int code = NetLocalGroupGetMembers(IntPtr.Zero, group, 0, out buffer, -1, out read, out total, IntPtr.Zero);
    if (code != 0) throw new System.ComponentModel.Win32Exception(code);
    try
    {
        string[] result = new string[read];
        for (int i = 0; i < read; i++)
        {
            result[i] = new System.Security.Principal.SecurityIdentifier(Marshal.ReadIntPtr(buffer, i * IntPtr.Size)).Value;
        }
        return result;
    }
    finally { NetApiBufferFree(buffer); }
}

// 1: correct, 0: wrong, -1: unknown. A wrong password adds one failed attempt
public static int CheckPassword(string user, string password)
{
    IntPtr token;
    // LOGON32_LOGON_NETWORK, LOGON32_PROVIDER_DEFAULT
    if (LogonUser(user, ".", password, 3, 0, out token))
    {
        CloseHandle(token);
        return 1;
    }
    switch (Marshal.GetLastWin32Error())
    {
        case 1326:
            return 0;
        // The password is correct, but the account is restricted
        case 1327:
        case 1328:
        case 1329:
        case 1330:
        case 1331:
        case 1385:
        case 1793:
        case 1907:
            return 1;
        default:
            return -1;
    }
}
'@

# 由登入的使用者以自己的身分執行。沒有參數時顯示視窗；-Terminal 用於 SSH。
# 每一行 MUST NOT 以單引號接 @ 開頭，否則這個字串會提早結束
$AccountsReminderSource = @'
# 由 provision 的 accounts.ps1 寫入，還原時刪除。仍使用公開的預設密碼時，提醒目前登入的使用者
param([switch]$Terminal)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# 公開的預設值，不是機密
$DefaultPassword = '@PASSWORD@'

# 機碼不存在時是 $null
function Get-ReminderRecord {
    param([string]$Hive, [string]$Path, [string]$TimeName, [string]$FlagName)
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]$Hive, [Microsoft.Win32.RegistryView]::Registry64)
    $key = $base.OpenSubKey($Path)
    if ($null -eq $key) { return $null }
    try {
        $time = [string]$key.GetValue($TimeName, '')
        $flag = [string]$key.GetValue($FlagName, '')
    } finally {
        $key.Dispose()
    }
    return [pscustomobject]@{ Time = $time; IsDefault = $flag -eq '1' }
}

function Set-ReminderValue {
    param([string]$Name, [object]$Value)
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\provision')
    try {
        $key.SetValue($Name, $Value)
    } finally {
        $key.Dispose()
    }
}

# 判斷的順序與 accounts.ps1 相同
function Test-ReminderDefault {
    param([object]$User, [object]$Machine)
    $time = '0'
    if ($null -ne $User.PasswordLastSet) { $time = [string]([DateTime]$User.PasswordLastSet).ToUniversalTime().Ticks }
    if ($Machine.Time -ceq $time) { return $Machine.IsDefault }
    $own = Get-ReminderRecord 'CurrentUser' 'Software\provision' 'PasswordChecked' 'PasswordIsDefault'
    if ($null -ne $own -and $own.Time -ceq $time) { return $own.IsDefault }

    Add-Type -Namespace Provision -Name Accounts -MemberDefinition '@NATIVE@'
    try {
        $threshold = [Provision.Accounts]::GetLockoutThreshold()
    } catch {
        return $false
    }
    if ($threshold -ge 1 -and $threshold -le 4) { return $false }
    $result = [Provision.Accounts]::CheckPassword($User.Name, $DefaultPassword)
    if ($result -lt 0) { return $false }
    # 先寫結果再寫時間：時間相符時，結果一定是這個密碼的
    Set-ReminderValue 'PasswordIsDefault' ([int]$result)
    Set-ReminderValue 'PasswordChecked' $time
    return $result -eq 1
}

# 登入與連線可能同時觸發；依序判斷，同一個密碼才不會驗證兩次
function Invoke-ReminderCheck {
    param([object]$User, [object]$Machine)
    $mutex = $null
    $owned = $false
    try {
        try {
            $mutex = [Threading.Mutex]::new($false, "Global\provision-password-reminder-$($User.SID.Value)")
            $owned = $mutex.WaitOne(60000)
        } catch {
            # 前一個行程沒有釋放時仍會取得；無法建立時照常判斷
            $owned = $_.Exception.GetBaseException() -is [Threading.AbandonedMutexException]
        }
        return Test-ReminderDefault $User $Machine
    } finally {
        if ($owned) { $mutex.ReleaseMutex() }
        if ($null -ne $mutex) { $mutex.Dispose() }
    }
}

function Show-ReminderWindow {
    param([string]$Text)
    $program = Join-Path ([Environment]::SystemDirectory) 'msg.exe'
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        # 沒有 /W，所以不等待使用者關閉
        $null = & $program $session '/TIME:600' $Text
        if ($LASTEXITCODE -eq 0) { return $true }
        Start-Sleep -Seconds 3
    }
    return $false
}

function Invoke-Reminder {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    # 沒有機器層級的紀錄表示不在清單中
    $machine = Get-ReminderRecord 'LocalMachine' "@KEY@\$sid" 'Checked' 'IsDefault'
    if ($null -eq $machine) { return }
    $user = Get-LocalUser -SID $sid
    if (-not (Invoke-ReminderCheck $user $machine)) { return }

    $chinese = "帳號 $($user.Name) 目前使用公開的預設密碼，請立即更改。"
    $english = "Account $($user.Name) is using the public default password. Change it now."
    if ($Terminal) {
        Write-Host $chinese
        Write-Host '更改方式：以遠端桌面登入後按 Ctrl+Alt+End，再選擇變更密碼；系統管理員也可執行 net user <帳號> *'
        Write-Host $english
        Write-Host 'How: sign in with Remote Desktop, press Ctrl+Alt+End and choose Change a password; administrators can also run net user <account> *'
        $shown = $true
    } else {
        # msg.exe 的訊息可能有 255 個字元的上限（待確認），所以保持簡短
        $text = "$chinese 按 Ctrl+Alt+End（本機是 Ctrl+Alt+Del）變更密碼。 " +
            "$english Press Ctrl+Alt+End (Ctrl+Alt+Del locally)."
        $shown = Show-ReminderWindow $text
    }
    if ($shown) { Set-ReminderValue 'RemindedAt' ([string][DateTime]::UtcNow.Ticks) }
}

try {
    Invoke-Reminder
} catch {
    # 任何失敗都不影響登入
    $null = $_
}
exit 0
'@

# 只能含 ASCII。每行以 @ 開頭，不改變使用者的 echo 狀態
$AccountsReminderCommand = @(
    '@"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0password-reminder.ps1" -Terminal <nul'
    '@exit /b 0'
    ''
) -join "`r`n"

# ---- 清單與密碼的輸入 ----

# 只檢查格式；輸出 Name 與 Groups（名稱或 SID）。訊息不含不認得的欄位的值
function ConvertFrom-AccountsList {
    param([string]$Text)
    if ($Text -eq '') {
        [pscustomobject]@{ Name = 'bigred'; Groups = [string[]]@($script:AccountsAdminGroup) }
        return
    }
    $value = $null
    try {
        $value = ConvertFrom-Json -InputObject $Text
    } catch {
        # 原本的例外訊息可能含有整份內容
        Stop-Provision 2 'PROVISION_ACCOUNTS 不是有效的 JSON'
    }
    if ($value -isnot [array] -or $value.Count -lt 1 -or $value.Count -gt 50) {
        Stop-Provision 2 'PROVISION_ACCOUNTS 必須是 1 到 50 筆的 JSON 陣列'
    }
    $seen = @{}
    for ($index = 0; $index -lt $value.Count; $index++) {
        $where = "PROVISION_ACCOUNTS 第 $($index + 1) 筆"
        $entry = $value[$index]
        if ($entry -isnot [Management.Automation.PSCustomObject]) { Stop-Provision 2 "${where}必須是物件" }
        foreach ($property in $entry.PSObject.Properties) {
            if (@('name', 'groups') -cnotcontains $property.Name) {
                Stop-Provision 2 "${where}有不認得的欄位 $($property.Name)；密碼只能以環境變數帶入"
            }
        }
        foreach ($field in 'name', 'groups') {
            if ($null -eq $entry.PSObject.Properties[$field]) { Stop-Provision 2 "${where}缺少 $field" }
        }
        $name = $entry.PSObject.Properties['name'].Value
        if ($name -isnot [string] -or $name -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._-]{0,19}\z' -or $name.EndsWith('.')) {
            Stop-Provision 2 "${where}的 name 不正確：1 到 20 個英文字母、數字或 . _ -，以字母或數字開頭，結尾不是 ."
        }
        if ($seen.ContainsKey($name)) { Stop-Provision 2 "${where}的 name 重複：$name" }
        $seen[$name] = $true
        $groups = $entry.PSObject.Properties['groups'].Value
        if ($groups -isnot [array]) { Stop-Provision 2 "${where}的 groups 必須是陣列" }
        foreach ($group in $groups) {
            if ($group -isnot [string] -or $group.Trim() -eq '') { Stop-Provision 2 "${where}的 groups 必須是群組名稱或 SID" }
        }
        [pscustomobject]@{ Name = $name; Groups = [string[]]@($groups) }
    }
}

# 全部本機群組的 Name 與 Sid
function Get-AccountsLocalGroup {
    Get-LocalGroup -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Sid = $_.SID.Value } }
}

# 把群組換成 SID 並加上 Remote Desktop Users；群組不存在時停止
function Resolve-AccountsList {
    param([object[]]$Accounts)
    $known = @(Get-AccountsLocalGroup)
    $number = 0
    foreach ($account in $Accounts) {
        $number++
        $where = "PROVISION_ACCOUNTS 第 $number 筆"
        if ($account.Name -eq [Environment]::MachineName) { Stop-Provision 2 "${where}的 name 與電腦同名：$($account.Name)" }
        if (@($known | Where-Object { $_.Name -eq $account.Name }).Count -gt 0) {
            Stop-Provision 2 "${where}的 name 與本機群組同名：$($account.Name)"
        }
        $sids = @()
        foreach ($group in $account.Groups) {
            $found = @($known | Where-Object { $_.Sid -eq $group -or $_.Name -eq $group })
            if ($found.Count -eq 0) { Stop-Provision 2 "${where}的群組不存在：$group" }
            if ($sids -contains $found[0].Sid) { Stop-Provision 2 "${where}的群組重複：$group" }
            $sids += $found[0].Sid
        }
        if ($sids -notcontains $script:AccountsRemoteGroup) { $sids += $script:AccountsRemoteGroup }
        [pscustomobject]@{ Name = $account.Name; Groups = [string[]]$sids }
    }
}

# 帳號名稱對應到帶入的密碼；訊息只含變數的名稱
function Get-AccountsSuppliedPassword {
    param([string[]]$Names)
    $variables = [Environment]::GetEnvironmentVariables()
    $result = @{}
    foreach ($variable in @($variables.Keys)) {
        if ($variable -notmatch '\APROVISION_(.*)_PASSWORD\z') { continue }
        $name = $Matches[1]
        if ($Names -notcontains $name) { Stop-Provision 2 "環境變數 $variable 的帳號不在清單內" }
        if ([string]$variables[$variable] -eq '') { Stop-Provision 2 "環境變數 $variable 是空的" }
        $result[$name] = [string]$variables[$variable]
    }
    return $result
}

# ---- 帳號、群組與系統的規則 ----

function Initialize-AccountsNative {
    if ($null -ne ('Provision.Accounts' -as [type])) { return }
    # 編譯時的暫存檔放在受保護的目錄；使用者自己的暫存目錄可由未提升權限的程式更換內容
    $temp = Get-ProvisionTemp
    $saved = @{ TEMP = $env:TEMP; TMP = $env:TMP }
    try {
        $env:TEMP = $temp
        $env:TMP = $temp
        Add-Type -Namespace Provision -Name Accounts -MemberDefinition $script:AccountsNative -ErrorAction Stop
    } finally {
        $env:TEMP = $saved.TEMP
        $env:TMP = $saved.TMP
    }
}

# 列出全部再篩選：找不到與無法讀取不會混在一起
function Get-AccountsUser {
    Get-LocalUser -ErrorAction Stop
}

function Find-AccountsUser {
    param([string]$Name)
    Get-AccountsUser | Where-Object { $_.Name -eq $Name }
}

# 不用 Get-LocalGroupMember：群組內有已刪除帳號的 SID 時它會失敗。輸出 SID；群組不存在時不輸出
function Get-AccountsGroupMember {
    param([string]$GroupSid)
    $groups = @(Get-AccountsLocalGroup | Where-Object { $_.Sid -eq $GroupSid })
    if ($groups.Count -eq 0) { return }
    Initialize-AccountsNative
    [Provision.Accounts]::GetGroupMembers($groups[0].Name)
}

function Test-AccountsComplexity {
    $file = Join-Path (Get-ProvisionTemp) 'security-policy.inf'
    $null = Invoke-ProvisionCommand 'secedit.exe' @('/export', '/cfg', $file, '/areas', 'SECURITYPOLICY')
    $match = [regex]::Match([IO.File]::ReadAllText($file), '(?m)^\s*PasswordComplexity\s*=\s*(\d+)')
    if (-not $match.Success) { Stop-Provision 1 '無法讀取這台機器的密碼複雜性規則' }
    return $match.Groups[1].Value -ne '0'
}

function Get-AccountsPasswordPolicy {
    Initialize-AccountsNative
    return [pscustomobject]@{
        MinimumLength = [Provision.Accounts]::GetMinimumPasswordLength(); Complexity = Test-AccountsComplexity
    }
}

# 不符合規則的原因，符合時是空字串；只包含能事先判斷的規則，其他由 Windows 在設定時判斷
function Get-AccountsPasswordProblem {
    param([string]$Name, [string]$Password, [object]$Policy)
    if ($Password.Length -lt $Policy.MinimumLength) { return "少於 $($Policy.MinimumLength) 個字元" }
    if (-not $Policy.Complexity) { return '' }
    $kinds = @{}
    foreach ($char in $Password.ToCharArray()) {
        # Windows 把沒有大小寫的文字（例如中文）算成另一種
        $kind = if ([char]::IsUpper($char)) {
            'upper'
        } elseif ([char]::IsLower($char)) {
            'lower'
        } elseif ([char]::IsDigit($char)) {
            'digit'
        } elseif ([char]::IsLetter($char)) {
            'letter'
        } else {
            'other'
        }
        $kinds[$kind] = $true
    }
    if ($kinds.Count -lt 3) { return '大寫、小寫、數字與符號至少要有三種' }
    if ($Name.Length -ge 3 -and $Password.IndexOf($Name, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return '不可含有帳號名稱' }
    return ''
}

# 讀取並檢查全部輸入，都通過才設定 AccountsList；這時還沒有改動系統。第二次呼叫時不做事
function Initialize-AccountsInput {
    if ($null -ne $script:AccountsList) { return }
    $parsed = @(ConvertFrom-AccountsList ([string]$env:PROVISION_ACCOUNTS))
    $passwords = Get-AccountsSuppliedPassword @($parsed | ForEach-Object { $_.Name })
    $list = @(Resolve-AccountsList $parsed)

    Assert-ProvisionRemoteDesktopAllowed
    $policy = $null
    foreach ($account in $list) {
        $name = $account.Name
        $users = @(Find-AccountsUser $name)
        if ($users.Count -gt 0 -and -not $users[0].Enabled) {
            Stop-Provision 1 "帳號 $name 已停用，不自動啟用；請先啟用它，或從清單移除"
        }
        $supplied = $passwords.ContainsKey($name)
        if ($users.Count -gt 0 -and -not $supplied) { continue }
        if ($null -eq $policy) { $policy = Get-AccountsPasswordPolicy }
        $password = if ($supplied) { $passwords[$name] } else { $script:AccountsDefaultPassword }
        $problem = Get-AccountsPasswordProblem $name $password $policy
        if ($problem) {
            $source = if ($supplied) { '帶入的密碼' } else { '公開的預設密碼' }
            Stop-Provision 1 "帳號 ${name}：${source}不符合這台機器的密碼規則（$problem）"
        }
    }

    $shell = Get-ProvisionRegistryValue 'HKLM\SOFTWARE\OpenSSH' 'DefaultShell'
    if ($shell.exists -and [string]$shell.data -notmatch '(?:\A|[\\/])cmd(?:\.exe)?"?\s*\z') {
        Write-ProvisionWarning 'OpenSSH 的 DefaultShell 不是 cmd.exe，以 SSH 登入時不會出現預設密碼的提醒'
    }
    $script:AccountsPasswords = $passwords
    $script:AccountsList = $list
}

# ---- 密碼狀態（data-model.md「密碼狀態」） ----

# 密碼的變更時間（UTC 的 ticks）；沒有時間時是 0
function Get-AccountsPasswordTime {
    param([string]$Sid)
    $user = Get-LocalUser -SID $Sid -ErrorAction Stop
    if ($null -eq $user.PasswordLastSet) { return '0' }
    return [string]([DateTime]$user.PasswordLastSet).ToUniversalTime().Ticks
}

# 機器層級的紀錄；不存在或不完整時是 $null
function Get-AccountsRecord {
    param([string]$Sid)
    $path = "$script:AccountsPasswordKey\$Sid"
    $checked = Get-ProvisionRegistryValue $path 'Checked'
    $flag = Get-ProvisionRegistryValue $path 'IsDefault'
    if ($checked.kind -ne 'String' -or $flag.kind -ne 'DWord') { return $null }
    return [pscustomobject]@{ Checked = [string]$checked.data; IsDefault = $flag.data -eq '1' }
}

# 只允許 SYSTEM 與 Administrators；Reader 另外可以讀取（ExecuteKey 的權限就是讀取）
function Set-AccountsKeySecurity {
    param([string]$Path, [string]$Reader = '')
    (Open-ProvisionKey $Path -Create).Dispose()
    $security = [Security.AccessControl.RegistrySecurity]::new()
    $security.SetAccessRuleProtection($true, $false)
    foreach ($trusted in $ProvisionTrustedSids) {
        $security.AddAccessRule([Security.AccessControl.RegistryAccessRule]::new(
                [Security.Principal.SecurityIdentifier]$trusted, 'FullControl', 'ContainerInherit', 'None', 'Allow'))
    }
    if ($Reader) {
        $security.AddAccessRule([Security.AccessControl.RegistryAccessRule]::new(
                [Security.Principal.SecurityIdentifier]$Reader, 'ExecuteKey', 'None', 'None', 'Allow'))
    }
    $key = Open-ProvisionKey $Path -FullControl
    try {
        $key.SetAccessControl($security)
    } finally {
        $key.Dispose()
    }
}

function Set-AccountsRecord {
    param([string]$Sid, [string]$Time, [bool]$IsDefault)
    $path = "$script:AccountsPasswordKey\$Sid"
    Set-AccountsKeySecurity $script:AccountsPasswordKey
    Set-AccountsKeySecurity $path $Sid
    # 先寫結果再寫時間：時間相符時，結果一定是這個密碼的
    Set-ProvisionRegistryValue $path 'IsDefault' 'DWord' ([int]$IsDefault)
    Set-ProvisionRegistryValue $path 'Checked' 'String' $Time
}

# 使用者層級的紀錄；使用者沒有登入時讀不到，是 $null
function Get-AccountsUserRecord {
    param([string]$Sid)
    $key = [Microsoft.Win32.Registry]::Users.OpenSubKey("$Sid\Software\provision")
    if ($null -eq $key) { return $null }
    try {
        $checked = $key.GetValue('PasswordChecked')
        $flag = $key.GetValue('PasswordIsDefault')
    } finally {
        $key.Dispose()
    }
    if ($checked -isnot [string] -or $flag -isnot [int]) { return $null }
    return [pscustomobject]@{ Checked = $checked; IsDefault = $flag -eq 1 }
}

# 讀不到時是 -1
function Get-AccountsLockoutThreshold {
    try {
        Initialize-AccountsNative
        return [Provision.Accounts]::GetLockoutThreshold()
    } catch {
        return -1
    }
}

# 以公開的預設值登入一次：1 是相同，0 是不同，-1 是無法確認
function Test-AccountsDefaultPassword {
    param([string]$Name)
    Initialize-AccountsNative
    return [Provision.Accounts]::CheckPassword($Name, $script:AccountsDefaultPassword)
}

# 目前的密碼是否為公開的預設值；依序判斷，第一個成立的就是結果。
# 結果寫回機器層級的紀錄，同一個密碼不會再驗證一次，否則可能累積成帳號鎖定
function Resolve-AccountsPassword {
    param([string]$Sid, [string]$Name)
    $time = Get-AccountsPasswordTime $Sid
    $record = Get-AccountsRecord $Sid
    if ($null -ne $record -and $record.Checked -ceq $time) { return $record.IsDefault }

    $own = Get-AccountsUserRecord $Sid
    if ($null -ne $own -and $own.Checked -ceq $time) {
        Set-AccountsRecord $Sid $time $own.IsDefault
        return $own.IsDefault
    }

    $threshold = Get-AccountsLockoutThreshold
    $result = -1
    if ($threshold -eq 0 -or $threshold -ge 5) { $result = Test-AccountsDefaultPassword $Name }
    if ($result -lt 0) {
        # 沒有驗證。空的時間不會與任何密碼相符，但小程式要有紀錄才知道這個帳號在清單中
        if ($null -eq $record) { Set-AccountsRecord $Sid '' $false }
        return $false
    }
    Set-AccountsRecord $Sid $time ($result -eq 1)
    return $result -eq 1
}

# ---- 建立與修改帳號 ----

# Installed 中的帳號 SID
function Get-AccountsCreated {
    Get-ProvisionInstalled | Where-Object { $_ -match '\Aaccount:(.+)\z' } | ForEach-Object { $_.Substring(8) }
}

# Installed 中替既有帳號加入的群組：User 與 Group 都是 SID
function Get-AccountsJoined {
    foreach ($line in @(Get-ProvisionInstalled)) {
        if ($line -match '\Amember:([^:]+):([^:]+)\z') { [pscustomobject]@{ User = $Matches[1]; Group = $Matches[2] } }
    }
}

function ConvertTo-AccountsSecret {
    param([string]$Password)
    return [Net.NetworkCredential]::new('', $Password).SecurePassword
}

# 建立之後的任何一步失敗時，刪除這個剛建立的帳號
function New-AccountsUser {
    param([object]$Account, [string]$Password)
    $name = $Account.Name
    $sid = ''
    try {
        $user = New-LocalUser -Name $name -Password (ConvertTo-AccountsSecret $Password) -PasswordNeverExpires -ErrorAction Stop
        $sid = $user.SID.Value
        Set-ProvisionInstalled (@(Get-ProvisionInstalled) + "account:$sid")
        foreach ($group in $Account.Groups) { Add-LocalGroupMember -SID $group -Member $sid -ErrorAction Stop }
        Set-AccountsRecord $sid (Get-AccountsPasswordTime $sid) ($Password -ceq $script:AccountsDefaultPassword)
    } catch {
        $reason = Get-ProvisionErrorText $_.Exception
        try {
            Undo-AccountsUser $name $sid
        } catch {
            Stop-Provision 1 "無法建立帳號 ${name}：${reason}；也無法刪除這個未完成的帳號：$(Get-ProvisionErrorText $_.Exception)"
        }
        Stop-Provision 1 "無法建立帳號 ${name}：${reason}；沒有留下這個帳號"
    }
}

function Undo-AccountsUser {
    param([string]$Name, [string]$Sid)
    # 呼叫前已確認原本沒有這個帳號
    foreach ($user in @(Find-AccountsUser $Name)) { Remove-LocalUser -SID $user.SID -ErrorAction Stop }
    if (-not $Sid) { return }
    Set-ProvisionInstalled @(Get-ProvisionInstalled | Where-Object { $_ -ne "account:$Sid" })
    Remove-ProvisionKeyTree "$script:AccountsPasswordKey\$Sid"
}

# 既有的帳號：補上群組，帶入密碼時才重設
function Update-AccountsUser {
    param([object]$Account, [string]$Sid)
    foreach ($group in $Account.Groups) {
        if (@(Get-AccountsGroupMember $group) -contains $Sid) { continue }
        Add-LocalGroupMember -SID $group -Member $Sid -ErrorAction Stop
        # 由本專案建立的帳號會整個刪除，不必記下群組
        if (@(Get-AccountsCreated) -notcontains $Sid) {
            Set-ProvisionInstalled (@(Get-ProvisionInstalled) + "member:${Sid}:$group")
        }
    }
    if ($script:AccountsPasswords.ContainsKey($Account.Name)) {
        $password = $script:AccountsPasswords[$Account.Name]
        Set-LocalUser -SID $Sid -Password (ConvertTo-AccountsSecret $password) -ErrorAction Stop
        Set-AccountsRecord $Sid (Get-AccountsPasswordTime $Sid) ($password -ceq $script:AccountsDefaultPassword)
    } elseif ($null -eq (Get-AccountsRecord $Sid)) {
        $null = Resolve-AccountsPassword $Sid $Account.Name
    }
}

function Set-AccountsUser {
    param([object]$Account)
    $name = $Account.Name
    $users = @(Find-AccountsUser $name)
    if ($users.Count -gt 0) {
        Update-AccountsUser $Account $users[0].SID.Value
    } else {
        $supplied = $script:AccountsPasswords.ContainsKey($name)
        New-AccountsUser $Account $(if ($supplied) { $script:AccountsPasswords[$name] } else { $script:AccountsDefaultPassword })
    }
    $script:AccountsPasswordDone[$name] = $true
}

# 每個未達成處輸出一個字串
function Get-AccountsUserUnmet {
    param([object]$Account)
    $name = $Account.Name
    if ($script:AccountsPasswords.ContainsKey($name) -and -not $script:AccountsPasswordDone.ContainsKey($name)) {
        "帳號 $name 帶入的密碼尚未設定"
    }
    $users = @(Find-AccountsUser $name)
    if ($users.Count -eq 0) {
        "帳號 $name 不存在"
        return
    }
    $sid = $users[0].SID.Value
    if (-not $users[0].Enabled) { "帳號 $name 已停用" }
    foreach ($group in $Account.Groups) {
        if (@(Get-AccountsGroupMember $group) -notcontains $sid) { "帳號 $name 不在群組 $group" }
    }
    # 只看有沒有紀錄：時間不同表示使用者改過密碼，由結尾與登入時的提醒重新判斷
    if ($null -eq (Get-AccountsRecord $sid)) { "帳號 $name 的密碼狀態還沒有檢查" }
}

# ---- 登入時的提醒 ----

# 檔名對應到內容的位元組
function Get-AccountsProgram {
    $source = $script:AccountsReminderSource.Replace('@NATIVE@', $script:AccountsNative)
    $source = $source.Replace('@PASSWORD@', $script:AccountsDefaultPassword)
    $source = $source.Replace('@KEY@', $script:AccountsPasswordKey.Substring($script:AccountsPasswordKey.IndexOf('\') + 1))
    # cmd.exe 會把 BOM 當成命令的一部分，所以只有 .ps1 使用
    return @{
        'password-reminder.ps1' = [byte[]]([byte[]](0xEF, 0xBB, 0xBF) + $ProvisionUtf8.GetBytes($source + "`n"))
        'password-reminder.cmd' = [Text.Encoding]::ASCII.GetBytes($script:AccountsReminderCommand)
    }
}

# 輸出內容不符或不存在的檔名
function Get-AccountsProgramUnmet {
    $programs = Get-AccountsProgram
    foreach ($name in @($programs.Keys)) {
        $path = Join-Path $script:AccountsDirectory $name
        if (-not [IO.File]::Exists($path) -or (Get-ProvisionFileHash $path) -cne (Get-ProvisionBytesHash $programs[$name])) { $name }
    }
}

# 權限由 Program Files 繼承：一般使用者只能讀取與執行
function Set-AccountsProgram {
    $programs = Get-AccountsProgram
    [void][IO.Directory]::CreateDirectory($script:AccountsDirectory)
    foreach ($name in @(Get-AccountsProgramUnmet)) {
        [IO.File]::WriteAllBytes((Join-Path $script:AccountsDirectory $name), [byte[]]$programs[$name])
    }
}

function Remove-AccountsProgram {
    if (-not [IO.Directory]::Exists($script:AccountsDirectory)) { return }
    foreach ($name in 'password-reminder.ps1', 'password-reminder.cmd') {
        [IO.File]::Delete((Join-Path $script:AccountsDirectory $name))
    }
    if (@([IO.Directory]::GetFileSystemEntries($script:AccountsDirectory)).Count -eq 0) {
        [IO.Directory]::Delete($script:AccountsDirectory)
    }
}

# 多人同時登入時各執行一次，所以 MultipleInstancesPolicy 必須是 Parallel
function New-AccountsTaskText {
    $execute = [Security.SecurityElement]::Escape((Get-ProvisionPowerShell))
    $program = Join-Path $script:AccountsDirectory 'password-reminder.ps1'
    $arguments = [Security.SecurityElement]::Escape(
        "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$program`"")
    return @"
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>provision: remind users who still use the public default password</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
    </LogonTrigger>
    <SessionStateChangeTrigger>
      <Enabled>true</Enabled>
      <StateChange>RemoteConnect</StateChange>
    </SessionStateChangeTrigger>
    <SessionStateChangeTrigger>
      <Enabled>true</Enabled>
      <StateChange>ConsoleConnect</StateChange>
    </SessionStateChangeTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <GroupId>S-1-5-32-545</GroupId>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>Parallel</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <Enabled>true</Enabled>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$execute</Command>
      <Arguments>$arguments</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

# Path 例如 Principals/Principal/GroupId；元素不存在時是 Default
function Get-AccountsXmlText {
    param([Xml.XmlNode]$Node, [string]$Path, [string]$Default = '')
    $query = @($Path.Split('/') | ForEach-Object { "*[local-name()='$_']" }) -join '/'
    $found = $Node.SelectSingleNode($query)
    if ($null -eq $found) { return $Default }
    return $found.InnerText.Trim()
}

# 影響提醒的欄位；匯出的 XML 可能省略預設值或多出其他欄位，所以不直接比對文字
function Get-AccountsTaskSummary {
    param([string]$Text)
    $task = ([xml]$Text).DocumentElement
    $group = Get-AccountsXmlText $task 'Principals/Principal/GroupId'
    if ($group -and $group -notmatch '\AS-1-') {
        try {
            $group = ([Security.Principal.NTAccount]$group).Translate([Security.Principal.SecurityIdentifier]).Value
        } catch {
            $group = 'unknown'
        }
    }
    $triggers = @($task.SelectNodes("*[local-name()='Triggers']/*") | ForEach-Object {
            $trigger = $_
            @(
                $trigger.LocalName
                Get-AccountsXmlText $trigger 'Enabled' 'true'
                foreach ($field in 'StateChange', 'UserId', 'Delay', 'EndBoundary') { Get-AccountsXmlText $trigger $field }
            ) -join '|'
        } | Sort-Object)
    $lines = @(
        $group
        Get-AccountsXmlText $task 'Principals/Principal/RunLevel' 'LeastPrivilege'
        Get-AccountsXmlText $task 'Settings/MultipleInstancesPolicy' 'IgnoreNew'
        Get-AccountsXmlText $task 'Settings/DisallowStartIfOnBatteries' 'true'
        Get-AccountsXmlText $task 'Settings/StopIfGoingOnBatteries' 'true'
        Get-AccountsXmlText $task 'Settings/RunOnlyIfIdle' 'false'
        Get-AccountsXmlText $task 'Settings/RunOnlyIfNetworkAvailable' 'false'
        Get-AccountsXmlText $task 'Settings/Enabled' 'true'
        Get-AccountsXmlText $task 'Settings/ExecutionTimeLimit' 'PT72H'
        [string]$task.SelectNodes("*[local-name()='Actions']/*").Count
        Get-AccountsXmlText $task 'Actions/Exec/Command'
        Get-AccountsXmlText $task 'Actions/Exec/Arguments'
    )
    return ($lines + $triggers) -join "`n"
}

function Get-AccountsScheduledTask {
    Get-ScheduledTask -TaskPath '\' -TaskName $script:AccountsTask -ErrorAction SilentlyContinue
}

function Test-AccountsTask {
    if ($null -eq (Get-AccountsScheduledTask)) { return $false }
    $now = [string](Export-ScheduledTask -TaskPath '\' -TaskName $script:AccountsTask -ErrorAction Stop)
    return (Get-AccountsTaskSummary $now) -eq (Get-AccountsTaskSummary (New-AccountsTaskText))
}

# cmd.exe 啟動時執行的內容。只有 SSH 的互動登入有 SSH_TTY；PROVISION_REMINDED 讓之後再啟動的 cmd.exe 不重複提醒
function Get-AccountsAutoRunPrefix {
    $program = Join-Path $script:AccountsDirectory 'password-reminder.cmd'
    return "(if defined SSH_TTY if not defined PROVISION_REMINDED (set `"PROVISION_REMINDED=1`"& call `"$program`"))"
}

# 把提醒放在原有的內容之前；括號之後以 & 接上，所以原有的內容一定會執行
function Join-AccountsAutoRun {
    param([string]$Current)
    # 先去掉已經加入的部分，例如路徑不同的舊內容
    $pattern = '\A\(if defined SSH_TTY if not defined PROVISION_REMINDED \(.*?password-reminder\.cmd"\)\)(?:& )?'
    $rest = [regex]::Replace($Current, $pattern, '')
    $prefix = Get-AccountsAutoRunPrefix
    if ($rest.Trim() -eq '') { return $prefix }
    return "$prefix& $rest"
}

# 不是文字的值 cmd.exe 不會執行，視為沒有內容
function Get-AccountsAutoRun {
    $value = Get-ProvisionRegistryValue $script:AccountsCommandKey 'AutoRun'
    $isText = @('String', 'ExpandString') -contains $value.kind
    return [pscustomobject]@{
        Exists = $isText
        Kind   = $(if ($isText) { $value.kind } else { 'String' })
        Text   = $(if ($isText) { [string]$value.data } else { '' })
    }
}

function Test-AccountsAutoRun {
    $now = Get-AccountsAutoRun
    return $now.Exists -and $now.Text -ceq (Join-AccountsAutoRun $now.Text)
}

function Set-AccountsAutoRun {
    $now = Get-AccountsAutoRun
    Set-ProvisionRegistryValue $script:AccountsCommandKey 'AutoRun' $now.Kind (Join-AccountsAutoRun $now.Text)
}

function Get-AccountsReminderUnmet {
    foreach ($name in @(Get-AccountsProgramUnmet)) { "$name 不存在或內容不符" }
    if (-not (Test-AccountsTask)) { "排程工作 $script:AccountsTask 不存在或內容不符" }
    if (-not (Test-AccountsAutoRun)) { 'AutoRun 沒有預設密碼的提醒' }
}

function Enable-AccountsReminder {
    Set-AccountsProgram
    if (-not (Test-AccountsTask)) {
        $null = Register-ScheduledTask -TaskPath '\' -TaskName $script:AccountsTask -Xml (New-AccountsTaskText) -Force -ErrorAction Stop
    }
    if (-not (Test-AccountsAutoRun)) { Set-AccountsAutoRun }
}

# ---- 執行結尾的提醒 ----

# 有紀錄且仍使用公開預設值的帳號，每個一行
function Get-AccountsNotice {
    $root = Open-ProvisionKey $script:AccountsPasswordKey
    if ($null -eq $root) { return }
    try {
        $sids = @($root.GetSubKeyNames())
    } finally {
        $root.Dispose()
    }
    foreach ($user in @(Get-AccountsUser | Sort-Object -Property Name)) {
        if ($sids -notcontains $user.SID.Value) { continue }
        $isDefault = $false
        try {
            $isDefault = Resolve-AccountsPassword $user.SID.Value $user.Name
        } catch {
            Write-ProvisionWarning "無法確認帳號 $($user.Name) 是否使用公開的預設密碼：$(Get-ProvisionErrorText $_.Exception)"
        }
        if ($isDefault) { "提醒：帳號 $($user.Name) 使用公開的預設密碼，請立即更改" }
    }
}

function Write-AccountsNoticeLine {
    param([string[]]$Lines)
    if ($env:PROVISION_NOTICE_FILE) {
        [IO.File]::AppendAllText($env:PROVISION_NOTICE_FILE, ($Lines -join "`n") + "`n", $ProvisionUtf8)
        return
    }
    $encoding = $null
    try {
        $encoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = $ProvisionUtf8
    } catch {
        # 沒有主控台；重新導向時的輸出仍是 UTF-8
        $encoding = $null
    }
    foreach ($line in $Lines) { Write-ProvisionLine $line }
    if ($null -ne $encoding) {
        try { [Console]::OutputEncoding = $encoding } catch { $encoding = $null }
    }
}

# 在流程結束後執行，成功、略過與失敗都一樣；不改變結束碼。已交給該版執行時由它提醒
function Write-AccountsNotice {
    if ($script:Action -ne 'apply' -or $script:ProvisionContext.Delegated) { return }
    # 流程的暫存目錄已經刪除，需要時重新建立
    $script:ProvisionContext.Temp = ''
    try {
        if (-not (Test-ProvisionAdministrator)) { return }
        $lines = @(Get-AccountsNotice)
        if ($lines.Count -gt 0) { Write-AccountsNoticeLine $lines }
    } catch {
        Write-ProvisionWarning "無法確認是否使用公開的預設密碼：$(Get-ProvisionErrorText $_.Exception)"
    } finally {
        $temp = $script:ProvisionContext.Temp
        if ($temp -and [IO.Directory]::Exists($temp)) {
            try { [IO.Directory]::Delete($temp, $true) } catch { Write-ProvisionWarning "無法刪除暫存目錄 $temp" }
        }
    }
}

# ---- 還原 ----

# 登入中、中斷連線的工作階段與 SSH 都會載入使用者設定檔
function Test-AccountsProfileLoaded {
    param([string]$Sid)
    $key = [Microsoft.Win32.Registry]::Users.OpenSubKey($Sid)
    if ($null -ne $key) {
        $key.Dispose()
        return $true
    }
    $profiles = @(Get-CimInstance -ClassName Win32_UserProfile -Filter "SID='$Sid'" -ErrorAction Stop)
    return @($profiles | Where-Object { $_.Loaded }).Count -gt 0
}

# 在任何改動之前判斷。只有會移除 Administrators 的成員時，才需要確認還有其他可用的管理帳號
function Assert-AccountsRestorable {
    $users = @(Get-AccountsUser)
    $created = @(Get-AccountsCreated)
    $current = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    foreach ($user in @($users | Where-Object { $created -contains $_.SID.Value })) {
        $sid = $user.SID.Value
        if ($sid -eq $current) { Stop-Provision 1 "會刪除目前執行的帳號 $($user.Name)；請改用其他管理帳號還原，沒有刪除任何帳號" }
        if (Test-AccountsProfileLoaded $sid) {
            Stop-Provision 1 "帳號 $($user.Name) 仍在登入中（包含中斷連線的工作階段與 SSH）；請先登出再還原，沒有刪除任何帳號"
        }
    }
    $removed = $created + @(Get-AccountsJoined | Where-Object { $_.Group -eq $script:AccountsAdminGroup } | ForEach-Object { $_.User })
    $admins = @(Get-AccountsGroupMember $script:AccountsAdminGroup)
    if (@($admins | Where-Object { $removed -contains $_ }).Count -eq 0) { return }
    $usable = @($users | Where-Object {
            $admins -contains $_.SID.Value -and $removed -notcontains $_.SID.Value -and $_.Enabled -and
            ($null -eq $_.AccountExpires -or $_.AccountExpires -gt [DateTime]::Now)
        })
    if ($usable.Count -eq 0) {
        Stop-Provision 1 '還原後沒有剩下可用的本機管理帳號；請先啟用或建立另一個管理帳號，沒有刪除任何帳號'
    }
}

# 只刪除帳號，保留使用者設定檔的目錄並印出位置
function Remove-AccountsUser {
    param([object]$User)
    $profilePath = Get-ProvisionRegistryValue "$script:AccountsProfileKey\$($User.SID.Value)" 'ProfileImagePath'
    Remove-LocalUser -SID $User.SID -ErrorAction Stop
    if (-not $profilePath.exists) { return }
    $directory = [Environment]::ExpandEnvironmentVariables([string]$profilePath.data)
    if ([IO.Directory]::Exists($directory)) { Write-ProvisionLine "已刪除帳號 $($User.Name)，保留它的檔案：$directory" }
}

# 可重複執行：已不存在的帳號、群組與成員都略過
function Restore-AccountsUser {
    foreach ($joined in @(Get-AccountsJoined)) {
        if (@(Get-AccountsGroupMember $joined.Group) -contains $joined.User) {
            Remove-LocalGroupMember -SID $joined.Group -Member $joined.User -ErrorAction Stop
        }
    }
    $created = @(Get-AccountsCreated)
    foreach ($user in @(Get-AccountsUser | Where-Object { $created -contains $_.SID.Value })) { Remove-AccountsUser $user }
}

function Disable-AccountsReminder {
    param([object]$AutoRun)
    if ($null -ne (Get-AccountsScheduledTask)) {
        Unregister-ScheduledTask -TaskPath '\' -TaskName $script:AccountsTask -Confirm:$false -ErrorAction Stop
    }
    Restore-ProvisionRegistryValue $AutoRun
    Remove-AccountsProgram
    Remove-ProvisionKeyTree $script:AccountsPasswordKey
}

function Restore-AccountsRemoteDesktop {
    param([object]$Original)
    $wasOpen = Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal)
    Restore-ProvisionRemoteDesktop 'accounts' $Original
    if ($wasOpen -and -not (Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal))) {
        Write-ProvisionLine '遠端桌面已設回套用前的關閉狀態；termwrap 或 rds-host 還沒有還原時，也不能以遠端桌面連線'
    }
}

# 每個不符處輸出一個字串
function Get-AccountsRestoreUnmet {
    param([object]$Original)
    $created = @(Get-AccountsCreated)
    foreach ($user in @(Get-AccountsUser | Where-Object { $created -contains $_.SID.Value })) { "帳號 $($user.Name) 還沒有刪除" }
    foreach ($joined in @(Get-AccountsJoined)) {
        if (@(Get-AccountsGroupMember $joined.Group) -contains $joined.User) { "群組 $($joined.Group) 還有套用時加入的帳號" }
    }
    if ($null -ne (Get-AccountsScheduledTask)) { "排程工作 $script:AccountsTask 還沒有刪除" }
    foreach ($name in 'password-reminder.ps1', 'password-reminder.cmd') {
        if ([IO.File]::Exists((Join-Path $script:AccountsDirectory $name))) { "$name 還沒有刪除" }
    }
    if (-not (Test-ProvisionRegistryValue $Original.autoRun)) { 'AutoRun 與原值不同' }
    if ($null -eq (Get-ProvisionMissingKey $script:AccountsPasswordKey)) { '密碼狀態的紀錄還沒有刪除' }
    Get-ProvisionRemoteDesktopRestoreUnmet 'accounts' $Original.remoteDesktop
}

# ---- 執行 ----

# Invoke-ProvisionItem 會結束腳本，但 finally 仍會執行，所以提醒一定在結果與錯誤之後（research.md R4）
try {
    Invoke-ProvisionItem -Name 'accounts' -Action $Action -Version $Version `
        -ReadOriginal {
            [ordered]@{
                remoteDesktop = Get-ProvisionRemoteDesktopOriginal
                autoRun       = Get-ProvisionRegistryValue $script:AccountsCommandKey 'AutoRun'
            }
        } `
        -TestApplied {
            # 已達成時不會執行 Prepare，所以輸入在這裡檢查；這時還沒有建立狀態
            Initialize-AccountsInput
            foreach ($account in $script:AccountsList) { Get-AccountsUserUnmet $account }
            Get-AccountsReminderUnmet
            Get-ProvisionRemoteDesktopUnmet 'accounts'
        } `
        -Apply {
            param($original, $prepared)
            # 先準備提醒：使用公開預設密碼的帳號一出現就會提醒
            Enable-AccountsReminder
            foreach ($account in $script:AccountsList) { Set-AccountsUser $account }
            Enable-ProvisionRemoteDesktop 'accounts'
        } `
        -Restore {
            param($original, $isDefault)
            Assert-AccountsRestorable
            Restore-AccountsUser
            Disable-AccountsReminder $original.autoRun
            Restore-AccountsRemoteDesktop $original.remoteDesktop
        } `
        -TestRestored {
            param($original, $isDefault)
            Get-AccountsRestoreUnmet $original
        } `
        -GetDefault {
            param($platform)
            if ($script:AccountsPlatforms -contains $platform) {
                @{
                    remoteDesktop = New-ProvisionRegistrySnapshot $script:ProvisionTerminalServerKey 'fDenyTSConnections' 'DWord' '1'
                    autoRun       = New-ProvisionRegistrySnapshot $script:AccountsCommandKey 'AutoRun'
                }
            }
        }
} finally {
    Write-AccountsNotice
}
