# provision:summary 啟用平衡電源計劃，並停用顯示、睡眠與休眠逾時
# provision:reboot no
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end

# 只改平衡計劃的六個逾時值與啟用中的計劃，不重置、不刪除任何計劃。0 表示永不逾時。
# 只讀取輸出中的 GUID 與十六進位數字，不依賴系統語言。

$PowerBalanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
$PowerGuidPattern = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
$PowerSettings = @(
    @{ Name = 'display'; Label = '顯示'; Subgroup = '7516b95f-f776-4464-8c53-06167f40cc99'; Setting = '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e' }
    @{ Name = 'sleep'; Label = '睡眠'; Subgroup = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Setting = '29f6c1db-86da-48c5-9fdb-f2b67b1f44da' }
    @{ Name = 'hibernate'; Label = '休眠'; Subgroup = '238c9fa8-0aad-41ed-83f4-97be242c8f20'; Setting = '9d7815a6-7ee4-497e-8888-515a05f02364' }
)

function Invoke-PowerCfg {
    param([string[]]$Arguments)
    return (Invoke-ProvisionCommand -File 'powercfg.exe' -Arguments $Arguments).Output
}

function Get-PowerSchemeList {
    [regex]::Matches((Invoke-PowerCfg @('/list')), $script:PowerGuidPattern) | ForEach-Object { $_.Value.ToLowerInvariant() }
}

function Get-PowerActiveScheme {
    $match = [regex]::Match((Invoke-PowerCfg @('/getactivescheme')), $script:PowerGuidPattern)
    if (-not $match.Success) { Stop-Provision 1 '無法讀取啟用的電源計劃' }
    return $match.Value.ToLowerInvariant()
}

# 平衡計劃的六個值，名稱是 <設定>.ac 與 <設定>.dc
function Get-PowerBalancedValues {
    if (@(Get-PowerSchemeList) -notcontains $script:PowerBalanced) {
        Stop-Provision 1 "平衡電源計劃（$($script:PowerBalanced)）不存在，沒有改動系統"
    }
    $values = [ordered]@{}
    foreach ($item in $script:PowerSettings) {
        # /qh 連隱藏的設定一起列出（待確認）
        $text = Invoke-PowerCfg @('/qh', $script:PowerBalanced, $item.Subgroup, $item.Setting)
        # 只看該設定 GUID 之後的內容；沒有列出它，或後面還有別的 GUID，都不能判斷哪兩個數字屬於它
        $parts = @($text -split [regex]::Escape($item.Setting))
        $numbers = @()
        if ($parts.Count -eq 2 -and $parts[1] -notmatch $script:PowerGuidPattern) {
            $numbers = @([regex]::Matches($parts[1], '(?m)0x([0-9a-fA-F]{8})[ \t\r]*$'))
        }
        # 最後兩個依序是插電與電池
        if ($numbers.Count -lt 2) { Stop-Provision 1 "無法讀取平衡計劃的$($item.Label)逾時值" }
        $values["$($item.Name).ac"] = [Convert]::ToInt64($numbers[$numbers.Count - 2].Groups[1].Value, 16)
        $values["$($item.Name).dc"] = [Convert]::ToInt64($numbers[$numbers.Count - 1].Groups[1].Value, 16)
    }
    return $values
}

# 只寫入不同的值：休眠已關閉時能否寫入休眠逾時待確認，相同時不需要寫
function Set-PowerBalancedValues {
    param([Collections.IDictionary]$Wanted)
    $now = Get-PowerBalancedValues
    foreach ($item in $script:PowerSettings) {
        foreach ($source in 'ac', 'dc') {
            $name = "$($item.Name).$source"
            if ($now[$name] -eq $Wanted[$name]) { continue }
            [void](Invoke-PowerCfg @("/set${source}valueindex", $script:PowerBalanced, $item.Subgroup, $item.Setting, [string]$Wanted[$name]))
        }
    }
}

# 原值記錄中的六個值
function Get-PowerOriginalValues {
    param([object]$Original)
    $values = [ordered]@{}
    foreach ($item in $script:PowerSettings) {
        foreach ($name in "$($item.Name).ac", "$($item.Name).dc") { $values[$name] = [long]$Original.balanced.$name }
    }
    return $values
}

Invoke-ProvisionItem -Name 'power' -Action $Action -Version $Version `
    -ReadOriginal {
        @{ active = Get-PowerActiveScheme; balanced = Get-PowerBalancedValues }
    } `
    -TestApplied {
        $values = Get-PowerBalancedValues
        if ((Get-PowerActiveScheme) -ne $script:PowerBalanced) { '啟用的電源計劃不是平衡' }
        foreach ($name in $values.Keys) {
            if ($values[$name] -ne 0) { "平衡計劃的 $name 不是 0" }
        }
    } `
    -Apply {
        $zero = @{}
        foreach ($item in $script:PowerSettings) {
            $zero["$($item.Name).ac"] = 0
            $zero["$($item.Name).dc"] = 0
        }
        Set-PowerBalancedValues $zero
        # 對啟用中的計劃改值後，要再啟用一次才生效
        [void](Invoke-PowerCfg @('/setactive', $script:PowerBalanced))
    } `
    -Restore {
        param($original)
        # 在改動任何值之前確認
        if (@(Get-PowerSchemeList) -notcontains $original.active) {
            Stop-Provision 1 "原本啟用的電源計劃（$($original.active)）已被刪除，無法還原，沒有改動系統"
        }
        Set-PowerBalancedValues (Get-PowerOriginalValues $original)
        [void](Invoke-PowerCfg @('/setactive', [string]$original.active))
    } `
    -TestRestored {
        param($original)
        $values = Get-PowerBalancedValues
        $wanted = Get-PowerOriginalValues $original
        if ((Get-PowerActiveScheme) -ne $original.active) { '啟用的電源計劃與原值不同' }
        foreach ($name in $wanted.Keys) {
            if ($values[$name] -ne $wanted[$name]) { "平衡計劃的 $name 與原值不同" }
        }
    }
