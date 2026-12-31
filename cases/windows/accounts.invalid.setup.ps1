# 清單、群組或密碼不正確時在改動前停止：沒有留下帳號與狀態，輸出不含密碼（FR-001、FR-003、Edge）
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$stage = Split-Path $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding $false
$system = [Environment]::SystemDirectory
# 只有小寫與數字，不符合複雜性規則；任何輸出都不可出現它
$secret = [Guid]::NewGuid().ToString('N')
$names = @('alice', 'bob', 'bigred', 'vision')

# 用 ProcessStartInfo 設定環境變數：$env: 不能設成空字串，會變成刪除
function Invoke-Script {
    param([string]$Name, [string]$Arguments = '', [hashtable]$Environment = @{})
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $system 'WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$(Join-Path $stage $Name)`" $Arguments"
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $utf8
    $info.StandardErrorEncoding = $utf8
    foreach ($key in $Environment.Keys) { $info.EnvironmentVariables[$key] = [string]$Environment[$key] }
    $process = [Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    $process.WaitForExit()
    return [pscustomobject]@{ Code = $process.ExitCode; Text = $output.Result + $errors.Result }
}

function Get-State {
    $result = Invoke-Script 'accounts.verify.ps1'
    if ($result.Code -ne 0) { throw "無法讀回狀態：$($result.Text)" }
    return @($result.Text -split '\r?\n' | Where-Object { $_ -like 'state: *' }) -join "`n"
}

function Assert-Rejected {
    param([string]$Label, [int]$Code, [hashtable]$Environment, [string]$Pattern = '')
    $result = Invoke-Script 'accounts.ps1' 'apply' $Environment
    if ($result.Text.Contains($secret)) { throw "${Label}：輸出含有密碼" }
    if ($result.Code -ne $Code) { throw "${Label}：結束碼應該是 $Code，實際是 $($result.Code)：`n$($result.Text)" }
    if ($Pattern -and $result.Text -notmatch $Pattern) { throw "${Label}：沒有指出是哪一筆：`n$($result.Text)" }
    $left = @(Get-LocalUser | ForEach-Object { $_.Name } | Where-Object { $names -contains $_ })
    if ($left.Count -gt 0) { throw "${Label}：留下帳號 $($left -join '、')" }
    $status = [string][Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\SOFTWARE\provision\accounts', 'Status', '')
    if ($status) { throw "${Label}：留下狀態 $status" }
}

# 用戶端預設沒有啟用複雜性規則，四個系統都先啟用
$work = Join-Path $env:SystemRoot "Temp\provision-case-$([Guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $work
$policy = @('[Unicode]', 'Unicode=yes', '[System Access]', 'PasswordComplexity = 1', '[Version]', 'signature="$CHICAGO$"', 'Revision=1', '')
[IO.File]::WriteAllText("$work\policy.inf", ($policy -join "`r`n"), [Text.Encoding]::Unicode)
$null = & "$system\secedit.exe" /configure /db "$work\policy.sdb" /cfg "$work\policy.inf" /areas SECURITYPOLICY /quiet
# 3 表示完成但有警告
if (@(0, 3) -notcontains $LASTEXITCODE) { throw "無法啟用密碼複雜性，結束碼是 $LASTEXITCODE" }

$random = ConvertTo-SecureString -String "Aa1-$secret" -AsPlainText -Force
$null = New-LocalUser -Name 'mallory' -Password $random -Disabled -ErrorAction Stop
$before = Get-State
if (-not $before) { throw '驗證腳本沒有輸出狀態' }

# 格式、群組與變數不正確：2
$lists = [ordered]@{
    '不是 JSON'      = "[{`"name`": `"alice`", `"groups`": [], `"password`": `"$secret`""
    '空的清單'         = '[]'
    '不是陣列'         = '{"name": "alice", "groups": []}'
    '缺少 groups'    = '[{"name": "alice"}]'
    '名稱不正確'        = '[{"name": "alice smith", "groups": []}]'
    '名稱重複'         = '[{"name": "alice", "groups": []}, {"name": "ALICE", "groups": []}]'
    '群組重複'         = '[{"name": "alice", "groups": ["S-1-5-32-544", "S-1-5-32-544"]}]'
}
foreach ($label in $lists.Keys) { Assert-Rejected $label 2 @{ PROVISION_ACCOUNTS = $lists[$label] } }

$list = "[{`"name`": `"alice`", `"groups`": []}, {`"name`": `"bob`", `"groups`": [], `"password`": `"$secret`"}]"
Assert-Rejected '有密碼欄位' 2 @{ PROVISION_ACCOUNTS = $list } '第\s*2\s*筆'
$list = '[{"name": "alice", "groups": []}, {"name": "bob", "groups": ["provision-no-such-group"]}]'
Assert-Rejected '群組不存在' 2 @{ PROVISION_ACCOUNTS = $list } '第\s*2\s*筆'
Assert-Rejected '多出的密碼變數' 2 @{ PROVISION_ALICE_PASSWORD = "Aa1-$secret" }
Assert-Rejected '空字串密碼' 2 @{ PROVISION_BIGRED_PASSWORD = '' }

# 密碼規則、停用的帳號與群組原則：1；排在前面的 alice 也不可建立
Assert-Rejected '密碼不符規則' 1 @{ PROVISION_BIGRED_PASSWORD = $secret }
$list = '[{"name": "alice", "groups": []}, {"name": "vision", "groups": []}]'
Assert-Rejected '公開預設值含帳號名稱' 1 @{ PROVISION_ACCOUNTS = $list }
$list = '[{"name": "alice", "groups": []}, {"name": "mallory", "groups": []}]'
Assert-Rejected '帳號已停用' 1 @{ PROVISION_ACCOUNTS = $list }
if ((Get-LocalUser -Name 'mallory' -ErrorAction Stop).Enabled) { throw '停用的帳號被啟用' }

$key = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
$null = New-ItemProperty -LiteralPath $key -Name 'fDenyTSConnections' -PropertyType DWord -Value 1 -ErrorAction Stop
Assert-Rejected '群組原則禁止遠端桌面' 1 @{}
Remove-ItemProperty -LiteralPath $key -Name 'fDenyTSConnections' -ErrorAction Stop

$after = Get-State
if ($after -cne $before) { throw "拒絕之後系統的狀態不同：`n$after" }
exit 0
