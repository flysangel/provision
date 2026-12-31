# 讀回 power 的狀態；不改動系統，不使用共用區段
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$powercfg = Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
$balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
$guid = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'

function Read-PowerCfg {
    param([string[]]$Arguments)
    $output = (& $script:powercfg @Arguments) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "powercfg $($Arguments -join ' ') 失敗，結束碼為 $LASTEXITCODE" }
    return $output
}

$state = @{}
$match = [regex]::Match((Read-PowerCfg @('/getactivescheme')), $guid)
if (-not $match.Success) { throw '無法讀取啟用的電源計劃' }
$state['active'] = $match.Value.ToLowerInvariant()

$settings = @(
    @('display', '7516b95f-f776-4464-8c53-06167f40cc99', '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e'),
    @('sleep', '238c9fa8-0aad-41ed-83f4-97be242c8f20', '29f6c1db-86da-48c5-9fdb-f2b67b1f44da'),
    @('hibernate', '238c9fa8-0aad-41ed-83f4-97be242c8f20', '9d7815a6-7ee4-497e-8888-515a05f02364')
)
foreach ($item in $settings) {
    $name, $subgroup, $setting = $item
    $parts = @((Read-PowerCfg @('/qh', $balanced, $subgroup, $setting)) -split [regex]::Escape($setting))
    if ($parts.Count -ne 2 -or $parts[1] -match $guid) { throw "powercfg 的輸出不是單一設定：$name" }
    $numbers = @([regex]::Matches($parts[1], '(?m)0x([0-9a-fA-F]{8})[ \t\r]*$'))
    if ($numbers.Count -lt 2) { throw "無法讀取逾時值：$name" }
    $state["balanced.$name.ac"] = [string][Convert]::ToInt64($numbers[$numbers.Count - 2].Groups[1].Value, 16)
    $state["balanced.$name.dc"] = [string][Convert]::ToInt64($numbers[$numbers.Count - 1].Groups[1].Value, 16)
}

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $unmet = @($names | Where-Object {
            $wanted = if ($_ -eq 'active') { $balanced } else { '0' }
            $state[$_] -ne $wanted
        })
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
