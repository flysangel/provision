# provision:summary 以 IIS Crypto 的最佳實務範本調整 TLS 通訊協定與加密套件
# provision:reboot yes
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end

# IIS Crypto CLI 4.0。上游的網址不含版本，以自行量測的 SHA-256 固定（research.md R6）
$IisCryptoUrl = 'https://www.nartac.com/Downloads/IISCrypto/IISCryptoCli.exe'
$IisCryptoSha256 = '013cc959714f52edd087ee8976abf2f645d354a8e76055b0040913a80889b39c'
# 沒有量測依據的初始值
$IisCryptoTimeout = 600

$SchannelKey = 'HKLM\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL'
$SuitePolicyKey = 'HKLM\SOFTWARE\Policies\Microsoft\Cryptography\Configuration\SSL\00010002'
$HttpKey = 'HKLM\SYSTEM\CurrentControlSet\Services\HTTP\Parameters'
# SCHANNEL 子樹以外，範本可能改動的值
$TlsValues = @(
    @{ Path = $SuitePolicyKey; Name = 'Functions' }
    @{ Path = 'HKLM\SYSTEM\CurrentControlSet\Control\Cryptography\Configuration\Local\SSL\00010002'; Name = 'Functions' }
    @{ Path = 'HKLM\SYSTEM\CurrentControlSet\Control\Lsa\FipsAlgorithmPolicy'; Name = 'Enabled' }
    @{ Path = $HttpKey; Name = 'EnableAltSvc' }
    @{ Path = $HttpKey; Name = 'EnableHttp3' }
)
$DisabledProtocols = @('SSL 2.0', 'SSL 3.0', 'TLS 1.0', 'TLS 1.1')
$WeakSuitePattern = '_(?:NULL|RC4|3DES|DES|EXPORT[0-9]*)(?:_|$)'

# 加密套件原則值的內容；MultiString 與以逗號分隔的字串都接受（範本寫入哪一種待確認）
function Get-TlsSuite {
    param([object]$Functions)
    if (@('String', 'ExpandString', 'MultiString') -notcontains $Functions.kind) { return }
    @($Functions.data) | ForEach-Object { ([string]$_).Split(',') } | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

# 範本的套件清單依系統不同，確切內容待實機量測後補上。在那之前，把執行範本後的內容記在狀態機碼的 Template：
# 與記下的相同才算已達成，所以沒有執行過、執行到一半、之後被改動或 IIS Crypto 換版時都會重新執行
function Get-TlsTemplateMark {
    param([object]$Functions)
    $text = Get-ProvisionDataText $Functions.kind $Functions.data
    return "$script:IisCryptoSha256 $(Get-ProvisionBytesHash $ProvisionUtf8.GetBytes($text))"
}

# 沒有 GetDefault：各系統的預設值尚未量測，記錄遺失時的還原會在改動前停止
Invoke-ProvisionItem -Name 'tls' -Action $Action -Version $Version `
    -ReadOriginal {
        @{
            schannel = Get-ProvisionRegistryTree $script:SchannelKey
            values   = @($script:TlsValues | ForEach-Object { Get-ProvisionRegistryValue $_.Path $_.Name })
        }
    } `
    -TestApplied {
        foreach ($side in 'Client', 'Server') {
            foreach ($protocol in $script:DisabledProtocols) {
                $enabled = Get-ProvisionRegistryValue "$script:SchannelKey\Protocols\$protocol\$side" 'Enabled'
                if ($enabled.kind -ne 'DWord' -or $enabled.data -ne '0') { "$protocol 的 $side 沒有停用" }
            }
            $enabled = Get-ProvisionRegistryValue "$script:SchannelKey\Protocols\TLS 1.2\$side" 'Enabled'
            $disabled = Get-ProvisionRegistryValue "$script:SchannelKey\Protocols\TLS 1.2\$side" 'DisabledByDefault'
            if ($enabled.kind -ne 'DWord' -or $enabled.data -eq '0' -or
                ($disabled.exists -and ($disabled.kind -ne 'DWord' -or $disabled.data -ne '0'))) {
                "TLS 1.2 的 $side 沒有啟用"
            }
        }
        $functions = Get-ProvisionRegistryValue $script:SuitePolicyKey 'Functions'
        $suites = @(Get-TlsSuite $functions)
        if ($suites.Count -eq 0) { '沒有設定加密套件順序' }
        $weak = @($suites | Where-Object { $_ -match $script:WeakSuitePattern })
        if ($weak.Count -gt 0) { "加密套件含有不安全的項目 $($weak -join ' ')" }
        $mark = Get-ProvisionRegistryValue (Get-ProvisionItemKey) 'Template'
        if (-not $mark.exists -or $mark.data -cne (Get-TlsTemplateMark $functions)) {
            '加密套件順序不是由這一版範本設定的內容'
        }
    } `
    -Prepare {
        Get-ProvisionDownload -Url $script:IisCryptoUrl -Sha256 $script:IisCryptoSha256 -Name 'IISCryptoCli.exe'
    } `
    -Apply {
        param($original, $prepared)
        # 先移除原則值，之後讀到的才一定是範本寫入的
        Remove-ProvisionRegistryValue $script:SuitePolicyKey 'Functions'
        # 待確認：四個系統都能以 SYSTEM 且無視窗執行，成功時結束碼是 0
        $null = Invoke-ProvisionCommand $prepared @('/template', 'best') -TimeoutSeconds $script:IisCryptoTimeout
        $functions = Get-ProvisionRegistryValue $script:SuitePolicyKey 'Functions'
        Set-ProvisionRegistryValue (Get-ProvisionItemKey) 'Template' 'String' (Get-TlsTemplateMark $functions)
    } `
    -Restore {
        param($original)
        Restore-ProvisionRegistryTree $original.schannel
        foreach ($value in @($original.values)) { Restore-ProvisionRegistryValue $value }
        Remove-ProvisionRegistryValue (Get-ProvisionItemKey) 'Template'
    } `
    -TestRestored {
        param($original)
        if (-not (Test-ProvisionRegistryTree $original.schannel)) { 'SCHANNEL 與原值不同' }
        foreach ($value in @($original.values)) {
            if (-not (Test-ProvisionRegistryValue $value)) { "$($value.path) 的 $($value.name) 與原值不同" }
        }
    } `
    -RebootMessage 'TLS 通訊協定與加密套件'
