# 在 alice 的遠端桌面工作階段內還原，不帶風險確認：連線中斷，還原仍要完成並回到套用前的狀態（Edge、FR-011）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$case = 'HKEY_LOCAL_MACHINE\SOFTWARE\provision-case'
$user = 'alice'
$sid = (Get-LocalUser -Name $user -ErrorAction Stop).SID.Value
$taskName = 'case-termwrap-restore'
$work = Join-Path $env:SystemRoot "Temp\provision-case-$([Guid]::NewGuid().ToString('N'))"

function Wait-Until {
    param([int]$Seconds, [scriptblock]$Test)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $found = & $Test
        if ($found -or $watch.Elapsed.TotalSeconds -ge $Seconds) { return $found }
        Start-Sleep -Seconds 2
    }
}

function Test-Desktop {
    foreach ($desktop in @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop)) {
        $owner = Invoke-CimMethod -InputObject $desktop -MethodName 'GetOwnerSid' -ErrorAction SilentlyContinue
        if ($null -ne $owner -and $owner.ReturnValue -eq 0 -and $owner.Sid -eq $sid) { return $true }
    }
    return $false
}

function Get-Status {
    return [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\termwrap', 'Status', '')
}

# 檔案不存在或還在寫入時是空字串
function Get-Note {
    param([string]$Name)
    # 沒有輸出的管線以 [string] 轉換時仍是 $null，所以放在字串內
    return "$(Get-Content -LiteralPath "$work\$Name" -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)".Trim()
}

# 完成：狀態是 restored，工作階段內的執行已結束，而且腳本自己的一次性工作已註銷。
# 前景可能隨連線結束，所以沒有結束碼不算失敗
function Test-Complete {
    $code = Get-Note 'code'
    if ($code -and $code -ne '0') { throw "工作階段內還原的結束碼是 ${code}：`n$(Get-Note 'output')" }
    if ((Get-Status) -cne 'restored') { return $false }
    $left = @(Get-ScheduledTask -TaskPath '\' -ErrorAction Stop | Where-Object {
            $_.TaskName -eq 'provision-termwrap' -or
            ($_.TaskName -eq $taskName -and @('Running', 'Queued') -contains [string]$_.State)
        })
    return $left.Count -eq 0
}

if ((Get-Status) -cne 'applied') { throw '前置不符：還沒有套用' }
if (-not (Wait-Until 180 { Test-Desktop })) { throw "$user 的桌面沒有出現" }

# 排程工作不會繼承這裡的環境變數，所以也沒有風險確認
$launcher = @'
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }
$env:PROVISION_RELEASE_URL = '@@RELEASE@@'
$env:PROVISION_RAW_URL = '@@RAW@@'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal $identity
$elevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$interactive = (Get-Process -Id $PID).SessionId -ne 0
[IO.File]::WriteAllText('@@WORK@@\started', "$($identity.User.Value),$elevated,$interactive")
& '@@POWERSHELL@@' -NoProfile -NonInteractive -ExecutionPolicy Bypass -File '@@SCRIPT@@' restore 2>&1 |
    ForEach-Object { [string]$_ } | Out-File -LiteralPath '@@WORK@@\output' -Encoding UTF8
[IO.File]::WriteAllText('@@WORK@@\code', [string]$LASTEXITCODE)
'@
$values = @{
    RELEASE = $env:PROVISION_RELEASE_URL; RAW = $env:PROVISION_RAW_URL; WORK = $work
    POWERSHELL = $powershell; SCRIPT = (Join-Path $stage 'termwrap.ps1')
}
foreach ($name in $values.Keys) { $launcher = $launcher.Replace("@@$name@@", $values[$name]) }
$null = [IO.Directory]::CreateDirectory($work)
[IO.File]::WriteAllText("$work\run.ps1", $launcher, (New-Object System.Text.UTF8Encoding $true))

# Interactive 使用已登入的工作階段，不需要密碼
$action = New-ScheduledTaskAction -Execute $powershell `
    -Argument "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$work\run.ps1`""
$principal = New-ScheduledTaskPrincipal -UserId "$([Environment]::MachineName)\$user" -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::FromMinutes(30))
$null = Register-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $action -Principal $principal -Settings $settings -ErrorAction Stop
Start-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction Stop

if (-not (Wait-Until 120 { Get-Note 'started' })) { throw "工作沒有在 $user 的工作階段內執行" }
$started = Get-Note 'started'
if ($started -cne "$sid,True,True") { throw "前置不符：應該以 $user 的系統管理員權限在工作階段內執行，實際是 $started" }
if (-not (Wait-Until 900 { Test-Complete })) {
    throw "工作階段內的還原沒有完成，狀態是「$(Get-Status)」：`n$(Get-Note 'output')"
}
Unregister-ScheduledTask -TaskPath '\' -TaskName $taskName -Confirm:$false -ErrorAction Stop
[IO.Directory]::Delete($work, $true)

$ErrorActionPreference = 'Continue'
$lines = @(& $powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $stage 'termwrap.verify.ps1') 2>&1 |
        ForEach-Object { [string]$_ })
if ($LASTEXITCODE -ne 0) { throw "無法讀回狀態：`n$($lines -join "`n")" }
$ErrorActionPreference = 'Stop'
$state = @($lines | Where-Object { $_ -like 'state: *' }) -join "`n"
$expected = [string][Microsoft.Win32.Registry]::GetValue($case, 'State', '')
if ($state -cne $expected) { throw "還原後的狀態與套用前不同，預期：`n$expected`n實際：`n$state" }
$hash = (Get-FileHash -LiteralPath (Join-Path ([Environment]::SystemDirectory) 'termsrv.dll') -Algorithm SHA256 -ErrorAction Stop).Hash
if ($hash -ne [string][Microsoft.Win32.Registry]::GetValue($case, 'TermsrvSha256', '')) { throw '還原後磁碟上的 termsrv.dll 不同' }
if (Test-Path -LiteralPath (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'provision\termwrap')) { throw '還原後 TermWrap 的目錄仍存在' }
exit 0
