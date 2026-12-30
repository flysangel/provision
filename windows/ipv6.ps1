# provision:summary 停用現有網路介面的 IPv6
# provision:reboot no
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end

# 只處理執行當時存在、且有 ms_tcpip6 繫結的網卡。不加 -IncludeHidden：隱藏的介面（例如 WAN Miniport）
# 是系統元件，使用者看不到也不能在網路連線中設定。四個系統實際列出的介面待確認。
# 網卡以 InterfaceGuid 識別；名稱可能含萬用字元，所以不傳給 cmdlet 的 -Name，改用管線傳繫結物件。

function Get-Ipv6Adapter {
    $bindings = @(Get-NetAdapterBinding -ComponentID 'ms_tcpip6' -ErrorAction Stop)
    foreach ($adapter in @(Get-NetAdapter -ErrorAction Stop)) {
        $binding = @($bindings | Where-Object { $_.Name -eq $adapter.Name })
        if ($binding.Count -eq 0) { continue }
        [pscustomobject]@{
            guid    = ([string]$adapter.InterfaceGuid).Trim([char[]]'{}').ToLowerInvariant()
            name    = [string]$adapter.Name
            enabled = [bool]$binding[0].Enabled
            binding = $binding[0]
        }
    }
}

# 還原時要啟用的 GUID：原本啟用的，加上記下原值之後才加入、由本專案停用的（記在 Installed）
function Get-Ipv6EnableList {
    param([object]$Original)
    $recorded = @($Original.adapters | Where-Object { $_.enabled } | ForEach-Object { [string]$_.guid })
    @($recorded + @(Get-ProvisionInstalled)) | Select-Object -Unique
}

# 還原時要停用的 GUID：原本就停用的
function Get-Ipv6DisableList {
    param([object]$Original)
    $Original.adapters | Where-Object { -not $_.enabled } | ForEach-Object { [string]$_.guid }
}

Invoke-ProvisionItem -Name 'ipv6' -Action $Action -Version $Version `
    -ReadOriginal {
        @{ adapters = @(Get-Ipv6Adapter | ForEach-Object { @{ guid = $_.guid; name = $_.name; enabled = $_.enabled } }) }
    } `
    -TestApplied {
        Get-Ipv6Adapter | Where-Object { $_.enabled } | ForEach-Object { "網卡 $($_.name) 的 IPv6 仍啟用" }
    } `
    -Apply {
        param($original)
        foreach ($adapter in @(Get-Ipv6Adapter | Where-Object { $_.enabled })) {
            # 原值不能重寫，之後才加入的網卡在停用前另外記下
            if ($null -ne $original -and @($original.adapters | ForEach-Object { $_.guid }) -notcontains $adapter.guid) {
                $added = @(Get-ProvisionInstalled)
                if ($added -notcontains $adapter.guid) { Set-ProvisionInstalled ($added + $adapter.guid) }
            }
            $adapter.binding | Disable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
        }
    } `
    -Restore {
        param($original)
        $current = @(Get-Ipv6Adapter)
        foreach ($guid in @(Get-Ipv6EnableList $original)) {
            $adapter = $current | Where-Object { $_.guid -eq $guid }
            if ($null -eq $adapter) {
                $name = @($original.adapters | Where-Object { $_.guid -eq $guid } | ForEach-Object { $_.name }) -join ''
                Write-ProvisionLine "網卡已不存在，略過：$(if ($name) { "$name " }){$guid}"
            } elseif (-not $adapter.enabled) {
                $adapter.binding | Enable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
            }
        }
        # 原本停用、套用後被啟用的也要設回（FR-016）
        $disabled = @(Get-Ipv6DisableList $original)
        foreach ($adapter in $current) {
            if ($adapter.enabled -and $disabled -contains $adapter.guid) {
                $adapter.binding | Disable-NetAdapterBinding -Confirm:$false -ErrorAction Stop
            }
        }
    } `
    -TestRestored {
        param($original)
        $wanted = @(Get-Ipv6EnableList $original)
        $disabled = @(Get-Ipv6DisableList $original)
        foreach ($adapter in @(Get-Ipv6Adapter)) {
            if (-not $adapter.enabled -and $wanted -contains $adapter.guid) { "網卡 $($adapter.name) 的 IPv6 仍停用" }
            if ($adapter.enabled -and $disabled -contains $adapter.guid) { "網卡 $($adapter.name) 的 IPv6 原本是停用" }
        }
    } `
    -GetDefault {
        # 依據 data-model.md「記錄遺失時的預設值」：各系統的 IPv6 預設全部啟用
        @{ adapters = @(Get-Ipv6Adapter | ForEach-Object { @{ guid = $_.guid; name = $_.name; enabled = $true } }) }
    }
