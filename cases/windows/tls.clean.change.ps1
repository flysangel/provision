# 還原後改成別的值，並移除 FIPS 的值以涵蓋原本不存在的情形。
# 再次套用時要以 HTTPS 下載，所以保留 TLS 1.2 與常用的套件
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$schannel = 'SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL'

function Set-Value {
    param([string]$Path, [string]$Name, [string]$Kind, [object]$Value)
    $key = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($Path)
    try { $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind) } finally { $key.Dispose() }
}

Set-Value "$schannel\Protocols\TLS 1.1\Server" 'Enabled' 'DWord' 1
Set-Value "$schannel\KeyExchangeAlgorithms\Diffie-Hellman" 'ServerMinKeyBitLength' 'DWord' 1024
Set-Value 'SYSTEM\CurrentControlSet\Services\HTTP\Parameters' 'EnableHttp3' 'DWord' 0

$suites = @(
    'TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384'
    'TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384'
    'TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256'
    'TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256'
)
Set-Value 'SOFTWARE\Policies\Microsoft\Cryptography\Configuration\SSL\00010002' 'Functions' 'String' ($suites -join ',')

$key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Lsa\FipsAlgorithmPolicy', $true)
if ($null -ne $key) {
    try { $key.DeleteValue('Enabled', $false) } finally { $key.Dispose() }
}
exit 0
