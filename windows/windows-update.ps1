# provision:summary 停用自動更新
# provision:reboot yes
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end

# 只寫政策值，不停止也不修改更新服務；是否生效以政策值為準（FR-014）。政策值本身不需重開機，
# 檔頭標 yes 是為了驗證重開機後仍有效，所以不提供 RebootMessage。
# 已知限制：網域的群組原則可能重新寫入這些值，本腳本不處理。

$PolicyKey = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$AuKey = "$PolicyKey\AU"
# AU 的值排在最後：還原時 AU 清空並刪除後，上層才會是空的，能一併清掉
$PolicyValues = @(
    @{ field = 'wuServer'; key = $PolicyKey; name = 'WUServer' }
    @{ field = 'wuStatusServer'; key = $PolicyKey; name = 'WUStatusServer' }
    @{ field = 'updateServiceUrlAlternate'; key = $PolicyKey; name = 'UpdateServiceUrlAlternate' }
    @{ field = 'useWuServer'; key = $AuKey; name = 'UseWUServer' }
    @{ field = 'noAutoUpdate'; key = $AuKey; name = 'NoAutoUpdate' }
)

Invoke-ProvisionItem -Name 'windows-update' -Action $Action -Version $Version `
    -ReadOriginal {
        $original = @{}
        foreach ($value in $script:PolicyValues) {
            $original[$value.field] = Get-ProvisionRegistryValue $value.key $value.name
        }
        $original
    } `
    -TestApplied {
        foreach ($value in $script:PolicyValues) {
            $now = Get-ProvisionRegistryValue $value.key $value.name
            if ($value.name -eq 'NoAutoUpdate') {
                if (-not $now.exists -or $now.kind -ne 'DWord' -or $now.data -ne '1') { 'NoAutoUpdate 不是 1' }
            } elseif ($now.exists) {
                "$($value.name) 仍存在"
            }
        }
    } `
    -Apply {
        foreach ($value in $script:PolicyValues) {
            if ($value.name -eq 'NoAutoUpdate') {
                Set-ProvisionRegistryValue $value.key $value.name 'DWord' 1
            } else {
                Remove-ProvisionRegistryValue $value.key $value.name
            }
        }
    } `
    -Restore {
        param($original)
        foreach ($value in $script:PolicyValues) { Restore-ProvisionRegistryValue $original.($value.field) }
    } `
    -TestRestored {
        param($original)
        foreach ($value in $script:PolicyValues) {
            if (-not (Test-ProvisionRegistryValue $original.($value.field))) { "$($value.name) 與原值不同" }
        }
    } `
    -GetDefault {
        # 依據 data-model.md「記錄遺失時的預設值」：各系統的五個值都不存在。空的政策機碼一併清掉
        $default = @{}
        foreach ($value in $script:PolicyValues) {
            $default[$value.field] = New-ProvisionRegistrySnapshot $value.key $value.name -MissingFrom $script:PolicyKey
        }
        $default
    }
