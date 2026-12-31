# provision:summary 以 TermWrap 讓多人同時使用遠端桌面（有授權風險）
# provision:reboot no
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end
# provision:remote-desktop begin
# provision:remote-desktop end

# 規則見 specs/007-windows-accounts-rdp 的 research.md R8、data-model.md 與 contracts/scripts.md。
# 不改寫磁碟上的 termsrv.dll，不讀寫防毒的設定。
#
# 重新啟動服務會中斷遠端桌面的連線，所以改動與還原都由一次性的 SYSTEM 排程工作執行，前景只準備檔案並等待結果。
# 工作執行放在狀態目錄 termwrap.restore 內的這支腳本：
#   apply    放入檔案、開啟遠端桌面、切換服務、確認生效；失敗時自行設回。狀態由它寫成 applied 或 restored（Invoke-TermwrapSwitch）
#   restore  共用區段的還原流程

$TermwrapTask = 'provision-termwrap'
$TermwrapRiskVariable = 'PROVISION_TERMWRAP_ACCEPT_RISK'
$TermwrapPlatforms = @('windows-10-22h2', 'windows-11-24h2')
# 服務重新啟動後，等待生效的上限；實測約 1.6 到 3 秒
$TermwrapActiveSeconds = 60
# 沒有量測依據的初始值。前景先放棄等待，工作仍可在自己的時限內完成
$TermwrapWaitMinutes = 15
$TermwrapTaskMinutes = 20
# 登錄的啟動類型對應到 sc.exe 使用的名稱
$TermwrapStartNames = @{ '2' = 'auto'; '3' = 'demand'; '4' = 'disabled' }
# 這個行程就是排程工作啟動的。這個目錄只有 SYSTEM 與 Administrators 可寫
$TermwrapInJob = Test-ProvisionSamePath $PSScriptRoot (Join-Path (Get-ProvisionStateDirectory) 'termwrap.restore')

# 排程工作的輸出沒有人看得到，所以同時留給前景轉印
function Write-TermwrapNote {
    param([string]$Text)
    Write-ProvisionLine $Text
    if ($script:TermwrapInJob -and $env:PROVISION_RESULT_FILE) {
        [IO.File]::AppendAllText("${env:PROVISION_RESULT_FILE}.notes", "$Text`n", $ProvisionUtf8)
    }
}

# ---- 改動前的檢查 ----

function Assert-TermwrapPlatform {
    if ($script:TermwrapPlatforms -cnotcontains (Get-ProvisionPlatform)) {
        Stop-Provision 3 'TermWrap 只用於 Windows 10 與 Windows 11；Windows Server 請改用遠端桌面工作階段主機（rds-host.ps1）'
    }
}

function Assert-TermwrapRisk {
    if ([Environment]::GetEnvironmentVariable($script:TermwrapRiskVariable) -ceq 'yes') { return }
    Write-ProvisionLine '授權風險：微軟的 Windows 用戶端授權條款不允許多個使用者同時使用同一台電腦。'
    Write-ProvisionLine 'TermWrap 不是微軟支援的功能，使用它不符合授權條款；它也可能被防毒軟體攔截，或在 Windows 更新後失效。請自行判斷並承擔風險。'
    Write-ProvisionLine "知道風險並確認要使用時，每次套用前先設定環境變數：`$env:$script:TermwrapRiskVariable = 'yes'"
    Stop-Provision 1 "沒有確認授權風險（$script:TermwrapRiskVariable 不是 yes），沒有下載也沒有改動系統"
}

# 是系統的 termsrv.dll 時為 $true
function Test-TermwrapSystemDll {
    param([object]$Value)
    if (-not $Value.exists) { return $false }
    $path = [Environment]::ExpandEnvironmentVariables([string]$Value.data)
    return Test-ProvisionSamePath $path (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll')
}

function Get-TermwrapServiceDll {
    return Get-ProvisionRegistryValue "$ProvisionTermServiceKey\Parameters" 'ServiceDll'
}

function Get-TermwrapDefaultServiceDll {
    return New-ProvisionRegistrySnapshot "$ProvisionTermServiceKey\Parameters" 'ServiceDll' 'ExpandString' '%SystemRoot%\System32\termsrv.dll'
}

function Assert-TermwrapServiceDll {
    if (Test-ProvisionTermWrapConfigured) { return }
    $value = Get-TermwrapServiceDll
    if (-not (Test-TermwrapSystemDll $value)) {
        Stop-Provision 1 "遠端桌面服務的 ServiceDll 不是系統的 termsrv.dll，可能已被其他軟體改過（$($value.data)）；無法保證還原，沒有改動系統"
    }
}

# ---- 下載 ----

# 檔名對應到內容的位元組。內容只留在記憶體，下載的檔案立即刪除
function Get-TermwrapPackage {
    $path = Get-ProvisionDownload -Url $ProvisionTermWrapUrl -Sha256 $ProvisionTermWrapSha256 -Name 'termwrap.zip'
    $files = @{}
    $stream = $null
    $archive = $null
    try {
        Add-Type -AssemblyName 'System.IO.Compression' -ErrorAction Stop
        $stream = [IO.File]::OpenRead($path)
        if ($stream.Length -ne $ProvisionTermWrapSize) { Stop-Provision 1 "檔案大小不符：$ProvisionTermWrapUrl" }
        $archive = [IO.Compression.ZipArchive]::new($stream)
        foreach ($name in $ProvisionTermWrapFiles.Keys) {
            $files[$name] = Read-TermwrapEntry $archive $name $ProvisionTermWrapFiles[$name]
        }
    } finally {
        if ($null -ne $archive) { $archive.Dispose() }
        if ($null -ne $stream) { $stream.Dispose() }
        [IO.File]::Delete($path)
    }
    return $files
}

function Read-TermwrapEntry {
    param([object]$Archive, [string]$Name, [hashtable]$Expected)
    $entries = @($Archive.Entries | Where-Object { $_.FullName.Replace('\', '/') -ceq "x64/$Name" })
    if ($entries.Count -ne 1 -or $entries[0].Length -ne $Expected.Size) { Stop-Provision 1 "下載的壓縮檔中，$Name 不存在或大小不符" }
    $source = $entries[0].Open()
    $buffer = [IO.MemoryStream]::new()
    try {
        $source.CopyTo($buffer)
    } finally {
        $source.Dispose()
    }
    $bytes = $buffer.ToArray()
    if ((Get-ProvisionBytesHash $bytes) -cne $Expected.Sha256) { Stop-Provision 1 "校驗碼不符：壓縮檔中的 $Name" }
    # 逗號避免陣列在回傳時被展開
    return , $bytes
}

# ---- 目前狀態 ----

# 輸出不存在、內容不符或無法讀取的檔名
function Get-TermwrapBadFile {
    $directory = Get-ProvisionTermWrapDirectory
    foreach ($name in $ProvisionTermWrapFiles.Keys) {
        $path = Join-Path $directory $name
        $good = $false
        try {
            $good = [IO.File]::Exists($path) -and (Get-ProvisionFileHash $path) -ceq $ProvisionTermWrapFiles[$name].Sha256
        } catch {
            # 防毒軟體可能鎖住檔案
            $good = $false
        }
        if (-not $good) { $name }
    }
}

# 服務的行程載入了我們的 TermWrap.dll；無法確認時當成已載入，呼叫者會重新啟動服務
function Test-TermwrapLoaded {
    try {
        $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='TermService'" -ErrorAction Stop
        if ($null -eq $service -or $service.ProcessId -eq 0) { return $false }
        Initialize-ProvisionServiceMemory
        $library = Join-Path (Get-ProvisionTermWrapDirectory) 'TermWrap.dll'
        $loaded = @([ProvisionServiceMemory]::GetModulePaths([int]$service.ProcessId) | Where-Object { Test-ProvisionSamePath $_ $library })
        return $loaded.Count -gt 0
    } catch {
        return $true
    }
}

# 每個未達成處輸出一個字串
function Get-TermwrapUnmet {
    $state = Get-ProvisionTermWrapState
    if ($state.Files -ne '完整') {
        "TermWrap 的檔案：$($state.Files)"
    } elseif ($state.Active -ne '是') {
        "TermWrap 沒有生效：$($state.Reason)"
    }
    if (-not $state.Configured) { '遠端桌面服務的 ServiceDll 不是 TermWrap.dll' }
    Get-ProvisionRemoteDesktopUnmet 'termwrap'
}

# 等到生效、檔案有問題或逾時，回傳最後的狀態
function Wait-TermwrapActive {
    param([int]$Seconds)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $state = Get-ProvisionTermWrapState
        if ($state.Active -eq '是' -or $state.Files -ne '完整' -or $watch.Elapsed.TotalSeconds -ge $Seconds) { return $state }
        Start-Sleep -Seconds 1
    }
}

# ---- 原值 ----

function Get-TermwrapSystemHash {
    return Get-ProvisionFileHash (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll')
}

# type 與 termsrvSha256 只供核對，還原時不寫入。listening 為 $true 時，還原後要確認遠端桌面的埠仍在接聽
function Get-TermwrapSnapshot {
    $serviceDll = Get-TermwrapServiceDll
    if (Test-ProvisionTermWrapConfigured) {
        # 狀態與記錄都不在了，但 TermWrap 仍設定著：不能把自己的設定當成原值
        Write-ProvisionWarning '沒有套用紀錄，但遠端桌面服務已使用 TermWrap；ServiceDll 的原值改記為 Windows 預設值'
        $serviceDll = Get-TermwrapDefaultServiceDll
    }
    $running = Test-ProvisionTermServiceRunning
    return [ordered]@{
        remoteDesktop = Get-ProvisionRemoteDesktopOriginal
        serviceDll    = $serviceDll
        service       = [ordered]@{
            type      = [string](Get-ProvisionRegistryValue $ProvisionTermServiceKey 'Type').data
            start     = [string](Get-ProvisionRegistryValue $ProvisionTermServiceKey 'Start').data
            running   = $running
            listening = $running -and (Test-ProvisionRemoteDesktopListening)
        }
        termsrvSha256 = Get-TermwrapSystemHash
    }
}

# 記錄遺失時的預設值，2026-12-31 由兩個用戶端乾淨的 VM 量測（research.md「實測：原始值」）；雜湊未知
function Get-TermwrapDefault {
    param([string]$Platform)
    if ($script:TermwrapPlatforms -cnotcontains $Platform) { return }
    return [ordered]@{
        remoteDesktop = New-ProvisionRegistrySnapshot $ProvisionTerminalServerKey 'fDenyTSConnections' 'DWord' '1'
        serviceDll    = Get-TermwrapDefaultServiceDll
        service       = [ordered]@{ type = '32'; start = '3'; running = $false; listening = $false }
        termsrvSha256 = ''
    }
}

# 記錄的原值；記錄無效時是預設值
function Get-TermwrapOriginal {
    param([string]$Platform)
    $record = (Read-ProvisionState).Record
    if ($null -ne $record) { return $record.original }
    # 與記錄相同，經過 JSON 往返
    return ConvertFrom-Json -InputObject (ConvertTo-ProvisionJson (Get-TermwrapDefault $Platform))
}

# ---- 服務 ----

# 相依的服務一起重新啟動。連線結束得慢時可能失敗，所以重試
function Restart-TermwrapService {
    for ($attempt = 1; ; $attempt++) {
        try {
            Restart-Service -Name 'TermService' -Force -WarningAction SilentlyContinue -ErrorAction Stop
            (Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Running', [TimeSpan]::FromSeconds(60))
            return
        } catch {
            if ($attempt -ge 3) { throw }
        }
        Start-Sleep -Seconds 5
    }
}

function Stop-TermwrapService {
    for ($attempt = 1; ; $attempt++) {
        try {
            Stop-Service -Name 'TermService' -Force -WarningAction SilentlyContinue -ErrorAction Stop
            (Get-Service -Name 'TermService' -ErrorAction Stop).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(60))
            return
        } catch {
            if ($attempt -ge 3) { throw }
        }
        Start-Sleep -Seconds 5
    }
}

# 呼叫前已設回 ServiceDll。沒有載入 TermWrap 時不重新啟動，所以重複還原不會再中斷連線
function Restore-TermwrapService {
    param([object]$Wanted)
    if (-not $Wanted.running) {
        Stop-TermwrapService
    } elseif (-not (Test-ProvisionTermServiceRunning)) {
        Start-ProvisionTermService
    } elseif (Test-TermwrapLoaded) {
        Restart-TermwrapService
    }
    if (Test-TermwrapStartChanged $Wanted) {
        # 經由服務管理員設定；直接寫登錄要到重開機才生效
        $null = Invoke-ProvisionCommand 'sc.exe' @('config', 'TermService', 'start=', $script:TermwrapStartNames[[string]$Wanted.start])
    }
}

function Test-TermwrapStartChanged {
    param([object]$Wanted)
    if (-not $script:TermwrapStartNames.ContainsKey([string]$Wanted.start)) { return $false }
    return [string](Get-ProvisionRegistryValue $ProvisionTermServiceKey 'Start').data -ne [string]$Wanted.start
}

# ---- 檔案 ----

# 服務停止後，它的行程可能稍晚才結束並放開檔案
function Remove-TermwrapPath {
    param([string]$Path)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ([IO.File]::Exists($Path)) {
        try {
            [IO.File]::SetAttributes($Path, 'Normal')
            [IO.File]::Delete($Path)
        } catch {
            if ($watch.Elapsed.TotalSeconds -ge 60) { throw }
            Start-Sleep -Seconds 1
        }
    }
}

# 只刪除自己的檔案；目錄空了才刪除，上一層與其他項目共用
function Remove-TermwrapFile {
    $directory = Get-ProvisionTermWrapDirectory
    foreach ($name in $ProvisionTermWrapFiles.Keys) { Remove-TermwrapPath (Join-Path $directory $name) }
    foreach ($path in @($directory, [IO.Path]::GetDirectoryName($directory))) {
        if ([IO.Directory]::Exists($path) -and @([IO.Directory]::GetFileSystemEntries($path)).Count -eq 0) {
            [IO.Directory]::Delete($path)
        }
    }
}

# 由工作的目錄放入檔案。權限由 Program Files 繼承：一般使用者只能讀取與執行
function Install-TermwrapFile {
    $bad = @(Get-TermwrapBadFile)
    if ($bad.Count -eq 0) { return }
    $directory = Get-ProvisionTermWrapDirectory
    # 內容不同的舊檔案可能正由服務使用，先停止才能更換
    if (@($bad | Where-Object { [IO.File]::Exists((Join-Path $directory $_)) }).Count -gt 0) { Stop-TermwrapService }
    [void][IO.Directory]::CreateDirectory($directory)
    foreach ($name in $bad) {
        $target = Join-Path $directory $name
        Remove-TermwrapPath $target
        [IO.File]::WriteAllBytes($target, [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $name)))
    }
    if (@(Get-TermwrapBadFile).Count -gt 0) { Stop-Provision 1 '放入 TermWrap 的檔案後，讀回的內容不符' }
}

# ---- 切換與設回；在排程工作內執行 ----

function Enable-TermwrapService {
    if (-not (Test-ProvisionTermWrapConfigured)) {
        $library = Join-Path (Get-ProvisionTermWrapDirectory) 'TermWrap.dll'
        Set-ProvisionRegistryValue "$ProvisionTermServiceKey\Parameters" 'ServiceDll' 'ExpandString' $library
    }
    # 已經載入並生效時不重新啟動，例如只需要修正防火牆規則
    if ((Test-TermwrapLoaded) -and (Wait-TermwrapActive 15).Active -eq '是') { return }
    Restart-TermwrapService
}

function Assert-TermwrapActive {
    $state = Wait-TermwrapActive $script:TermwrapActiveSeconds
    if ($state.Active -eq '是') {
        # 防毒軟體可能稍晚才處理檔案，所以隔幾秒再確認一次
        Start-Sleep -Seconds 5
        $state = Get-ProvisionTermWrapState
    }
    if ($state.Files -ne '完整') { Stop-Provision 1 "切換服務後，TermWrap 的檔案$($state.Files)" }
    if ($state.Active -ne '是') {
        $build = (Get-ProvisionRegistryValue $ProvisionSystemKey 'CurrentBuildNumber').data
        $revision = (Get-ProvisionRegistryValue $ProvisionSystemKey 'UBR').data
        Stop-Provision 1 "TermWrap 在目前的 Windows 版本（組建 $build.$revision）沒有生效：$($state.Reason)"
    }
    $unmet = @(Get-TermwrapUnmet)
    if ($unmet.Count -gt 0) { Stop-Provision 1 "切換服務後的狀態不符：$($unmet -join '；')" }
}

# 設回原值並移除檔案；可重複執行，不需要 TermWrap 的檔案還在。先處理服務，其他步驟失敗時仍有可用的服務
function Restore-TermwrapSystem {
    param([object]$Original)
    Restore-ProvisionRegistryValue $Original.serviceDll
    Restore-TermwrapService $Original.service

    $wasOpen = Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal)
    Restore-ProvisionRemoteDesktop 'termwrap' $Original.remoteDesktop
    $isOpen = Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal)
    if ($wasOpen -and -not $isOpen) {
        Write-TermwrapNote '遠端桌面已設回套用前的關閉狀態；之後才套用的 accounts 還沒有還原時，也不能以遠端桌面連線，需要時請再套用一次 accounts'
    }
    Remove-TermwrapFile

    # accounts 可能已先還原並關閉遠端桌面，這時不會接聽
    if ($Original.service.listening -and $isOpen -and -not (Test-ProvisionRemoteDesktopDenied)) { Wait-TermwrapListening }
}

function Wait-TermwrapListening {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-ProvisionRemoteDesktopListening)) {
        if ($watch.Elapsed.TotalSeconds -ge 60) { Stop-Provision 1 '設回原值後，遠端桌面的埠沒有接聽' }
        Start-Sleep -Seconds 1
    }
}

# 每個不符處輸出一個字串
function Get-TermwrapRestoreUnmet {
    param([object]$Original)
    if (-not (Test-ProvisionRegistryValue $Original.serviceDll)) { '遠端桌面服務的 ServiceDll 與原值不同' }
    if ((Test-ProvisionTermServiceRunning) -ne [bool]$Original.service.running) { '遠端桌面服務的執行狀態與原值不同' }
    if (Test-TermwrapStartChanged $Original.service) { '遠端桌面服務的啟動類型與原值不同' }
    $directory = Get-ProvisionTermWrapDirectory
    foreach ($name in $ProvisionTermWrapFiles.Keys) {
        if ([IO.File]::Exists((Join-Path $directory $name))) { "$name 還沒有刪除" }
    }
    Get-ProvisionRemoteDesktopRestoreUnmet 'termwrap' $Original.remoteDesktop
}

# 套用失敗時設回並以 1 停止。成功設回時狀態是 restored；設回也失敗時保留 applying 與記錄，可再次還原
function Stop-TermwrapApply {
    param([object]$Original, [string]$Reason)
    try {
        Restore-TermwrapSystem $Original
        $unmet = @(Get-TermwrapRestoreUnmet $Original)
        if ($unmet.Count -gt 0) { throw ($unmet -join '；') }
        # 與共用區段的還原相同：先改狀態再刪記錄
        Set-ProvisionStatus 'restored'
        Set-ProvisionInstalled @()
        $file = Join-Path (Get-ProvisionStateDirectory) 'termwrap.json'
        [IO.File]::Delete($file)
        [IO.File]::Delete("$file.pending")
    } catch {
        Stop-Provision 1 "${Reason}；設回原值時也失敗：$(Get-ProvisionErrorText $_.Exception)；請執行 termwrap.ps1 restore 再次還原"
    }
    Stop-Provision 1 "${Reason}；已回到套用前的狀態"
}

# 排程工作的 apply。前景可能已經結束，所以狀態在這裡就寫成最後的結果
function Invoke-TermwrapSwitch {
    $script:ProvisionContext.Item = 'termwrap'
    $run = Initialize-ProvisionRun -Name 'termwrap'
    if ((Read-ProvisionState).Status -cne 'applying') { Stop-Provision 1 '沒有正在進行的套用，沒有改動系統' }
    $original = Get-TermwrapOriginal $run.Platform
    try {
        Install-TermwrapFile
        Enable-ProvisionRemoteDesktop 'termwrap'
        Enable-TermwrapService
        Assert-TermwrapActive
        Set-ProvisionStatus 'applied'
        Set-ProvisionRegistryValue (Get-ProvisionItemKey) 'Version' 'String' $run.Version
    } catch {
        $reason = Get-ProvisionErrorText $_.Exception
        $bad = @(Get-TermwrapBadFile)
        if ($bad.Count -gt 0) {
            $reason += "；$($bad -join '、') 不見或內容不符，可能被防毒軟體攔截，本專案不改動防毒的設定"
        }
        Stop-TermwrapApply $original $reason
    }
    Complete-ProvisionItem '成功' '已套用 termwrap'
}

# ---- 排程工作 ----

function Get-TermwrapTask {
    Get-ScheduledTask -TaskPath '\' -TaskName $script:TermwrapTask -ErrorAction SilentlyContinue
}

function Test-TermwrapTaskBusy {
    $task = Get-TermwrapTask
    return $null -ne $task -and @('Running', 'Queued') -contains [string]$task.State
}

function Remove-TermwrapTask {
    if ($null -eq (Get-TermwrapTask)) { return }
    Unregister-ScheduledTask -TaskPath '\' -TaskName $script:TermwrapTask -Confirm:$false -ErrorAction Stop
}

# 前一次的前景因連線中斷而結束時，工作可能還在執行；等它寫下最後的狀態
function Wait-TermwrapIdle {
    if (-not (Test-TermwrapTaskBusy)) { return }
    Write-ProvisionLine "前一次的排程工作 $script:TermwrapTask 還在執行，等待它完成"
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while (Test-TermwrapTaskBusy) {
        if ($watch.Elapsed.TotalMinutes -ge $script:TermwrapWaitMinutes) {
            Stop-Provision 1 "排程工作 $script:TermwrapTask 仍在執行，沒有改動系統；請稍後再試"
        }
        Start-Sleep -Seconds 1
    }
}

function ConvertTo-TermwrapLiteral {
    param([string]$Text)
    return "'" + $Text.Replace("'", "''") + "'"
}

function New-TermwrapAction {
    param([string]$Execute, [string[]]$Lines)
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Lines -join "`n"))
    return New-ScheduledTaskAction -Execute $Execute `
        -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encoded"
}

# 與 New-ProvisionRestoreJob 的命令相同，但動作是 apply
function New-TermwrapApplyAction {
    param([object]$Job)
    return New-TermwrapAction $Job.Execute @(
        "`$env:PROVISION_RUN_DIR = $(ConvertTo-TermwrapLiteral $Job.Directory)"
        "`$env:PROVISION_RESULT_FILE = $(ConvertTo-TermwrapLiteral $Job.ResultFile)"
        "& $(ConvertTo-TermwrapLiteral (Join-Path $Job.Directory 'termwrap.ps1')) apply"
        'exit $LASTEXITCODE'
    )
}

# 工作的第二個動作，不依賴前景：有結果檔時最多等前景 60 秒讀取並刪除目錄，之後自行刪除，最後註銷工作。
# 重開機或超過時限而沒有執行清理時，工作沒有觸發程序，不會再執行；下次執行會先移除它
function New-TermwrapCleanupAction {
    param([object]$Job)
    return New-TermwrapAction $Job.Execute @(
        "`$directory = $(ConvertTo-TermwrapLiteral $Job.Directory)"
        "`$result = $(ConvertTo-TermwrapLiteral $Job.ResultFile)"
        'for ($i = 0; $i -lt 60 -and [IO.File]::Exists($result); $i++) { Start-Sleep -Seconds 1 }'
        'try { if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory, $true) } }'
        "finally { Unregister-ScheduledTask -TaskPath '\' -TaskName '$script:TermwrapTask' -Confirm:`$false }"
    )
}

# 由唯讀來源複製而來的檔案，不清除屬性就無法刪除
function Clear-TermwrapReadOnly {
    param([string]$Directory)
    if (-not [IO.Directory]::Exists($Directory)) { return }
    foreach ($file in [IO.Directory]::GetFiles($Directory)) { [IO.File]::SetAttributes($file, 'Normal') }
}

# 建立並啟動工作，回傳 New-ProvisionRestoreJob 的物件；丟出例外時工作沒有執行，也沒有留下檔案
function Start-TermwrapJob {
    param([object]$Run, [string]$Mode, [hashtable]$Files = @{})
    Remove-TermwrapTask
    Clear-TermwrapReadOnly (Join-Path (Get-ProvisionStateDirectory) 'termwrap.restore')
    $job = New-ProvisionRestoreJob $Run
    try {
        Clear-TermwrapReadOnly $job.Directory
        foreach ($name in $Files.Keys) { [IO.File]::WriteAllBytes((Join-Path $job.Directory $name), [byte[]]$Files[$name]) }
        $action = if ($Mode -eq 'restore') {
            New-ScheduledTaskAction -Execute $job.Execute -Argument $job.Arguments
        } else {
            New-TermwrapApplyAction $job
        }
        $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -ExecutionTimeLimit ([TimeSpan]::FromMinutes($script:TermwrapTaskMinutes)) -MultipleInstances IgnoreNew
        $null = Register-ScheduledTask -TaskPath '\' -TaskName $script:TermwrapTask -Action @($action, (New-TermwrapCleanupAction $job)) `
            -Principal $principal -Settings $settings -ErrorAction Stop
        Start-ScheduledTask -TaskPath '\' -TaskName $script:TermwrapTask -ErrorAction Stop
    } catch {
        $reason = Get-ProvisionErrorText $_.Exception
        try {
            Remove-TermwrapTask
            [IO.Directory]::Delete($job.Directory, $true)
        } catch {
            Write-ProvisionWarning "無法清理排程工作 $script:TermwrapTask 或 $($job.Directory)"
        }
        Stop-Provision 1 "無法啟動排程工作：$reason"
    }
    return $job
}

function Wait-TermwrapResult {
    param([object]$Job)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $idle = 0
    while (-not [IO.File]::Exists($Job.ResultFile)) {
        # 剛啟動時狀態可能還不是 Running，所以連續 10 次才算已結束
        $idle = if (Test-TermwrapTaskBusy) { 0 } else { $idle + 1 }
        if ($idle -ge 10) { Stop-Provision 1 "排程工作 $script:TermwrapTask 已結束，但沒有回報結果；請執行 termwrap.ps1 restore 還原" }
        if ($watch.Elapsed.TotalMinutes -ge $script:TermwrapWaitMinutes) {
            Stop-Provision 1 "等待 $script:TermwrapWaitMinutes 分鐘仍沒有結果；排程工作 $script:TermwrapTask 可能還在執行，請稍後再執行一次以確認"
        }
        Start-Sleep -Seconds 1
    }
}

# 等待結果、轉印訊息並清理；只輸出結果物件
function Complete-TermwrapJob {
    param([object]$Job)
    Wait-TermwrapResult $Job
    $outcome = Read-ProvisionResult $Job.ResultFile
    $notes = "$($Job.ResultFile).notes"
    if ([IO.File]::Exists($notes)) {
        foreach ($line in [IO.File]::ReadAllLines($notes, $ProvisionUtf8)) { Write-ProvisionLine $line }
    }
    try {
        [IO.Directory]::Delete($Job.Directory, $true)
    } catch {
        Write-ProvisionWarning "無法刪除 $($Job.Directory)，由排程工作清理"
    }
    # 清理動作發現結果檔消失後就會註銷工作
    for ($i = 0; $i -lt 90 -and $null -ne (Get-TermwrapTask); $i++) { Start-Sleep -Seconds 1 }
    if ($null -ne (Get-TermwrapTask)) { Write-ProvisionWarning "排程工作 $script:TermwrapTask 還沒有刪除；它不會自行再執行" }
    if ($null -eq $outcome) { Stop-Provision 1 '排程工作的結果檔內容不正確' }
    return $outcome
}

# ---- 前景 ----

function Invoke-TermwrapApply {
    param([object]$Run, [object]$Original, [hashtable]$Files)
    if ($null -eq $Original) { $Original = Get-TermwrapOriginal $Run.Platform }
    Write-ProvisionLine '由排程工作切換遠端桌面服務；經由遠端桌面執行時連線會中斷，安裝仍會完成，稍後可重新連線'
    $job = $null
    $reason = ''
    try {
        $job = Start-TermwrapJob $Run 'apply' $Files
    } catch {
        $reason = Get-ProvisionErrorText $_.Exception
    }
    if ($null -eq $job) { Stop-TermwrapApply $Original $reason }

    $outcome = Complete-TermwrapJob $job
    if ($outcome.result -cne '成功') { Stop-Provision 1 $outcome.reason }

    # 工作確認之後才出現的問題，例如檔案這時才被防毒軟體移除；一樣要回到套用前的狀態
    $unmet = @(Get-TermwrapUnmet)
    if ($unmet.Count -eq 0) { return }
    $reason = "套用後讀回的狀態不符：$($unmet -join '；')"
    $outcome = Complete-TermwrapJob (Start-TermwrapJob $Run 'restore')
    if ($outcome.result -ceq '失敗') { Stop-Provision 1 "${reason}；設回原值時也失敗：$($outcome.reason)" }
    Stop-Provision 1 "${reason}；已回到套用前的狀態"
}

function Invoke-TermwrapRestore {
    param([object]$Run)
    Wait-TermwrapIdle
    Write-ProvisionLine '由排程工作還原；經由遠端桌面執行時連線會中斷，還原仍會完成。套用前是關閉的遠端桌面，還原後不能再連線'
    return Complete-TermwrapJob (Start-TermwrapJob $Run 'restore')
}

if ($TermwrapInJob -and $Action -eq 'apply') {
    # 會結束腳本
    Invoke-ProvisionMain { Invoke-TermwrapSwitch }
}

Invoke-ProvisionItem -Name 'termwrap' -Action $Action -Version $Version `
    -SkipApply {
        # 每次套用最先執行；不輸出原因，所以不會因此略過
        Assert-TermwrapPlatform
        Assert-TermwrapRisk
        Wait-TermwrapIdle
    } `
    -ReadOriginal { Get-TermwrapSnapshot } `
    -TestApplied { Get-TermwrapUnmet } `
    -Prepare {
        Assert-ProvisionRemoteDesktopAllowed
        Assert-TermwrapServiceDll
        # 已生效、只有其他設定不符時不需要檔案，也不會重新啟動服務
        if ((Get-ProvisionTermWrapState).Active -eq '是') { @{} } else { Get-TermwrapPackage }
    } `
    -Apply {
        param($original, $prepared)
        # $Run 是共用區段 Invoke-ProvisionApply 的參數；Apply 沒有別的方式取得這趟的版本與目錄
        Invoke-TermwrapApply $Run $original $prepared
    } `
    -Restore {
        param($original, $isDefault)
        Restore-TermwrapSystem $original
        if ($original.termsrvSha256 -and (Get-TermwrapSystemHash) -cne $original.termsrvSha256) {
            Write-TermwrapNote '磁碟上的 termsrv.dll 與套用前不同；本專案不改寫它，可能是 Windows 更新換掉的，不影響還原'
        }
    } `
    -TestRestored {
        param($original, $isDefault)
        Get-TermwrapRestoreUnmet $original
    } `
    -GetDefault {
        param($platform)
        Get-TermwrapDefault $platform
    } `
    -RestoreRunner {
        param($run)
        Invoke-TermwrapRestore $run
    }
