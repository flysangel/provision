# 套用前改成非預設值，涵蓋名稱含 / 的機碼、空機碼、不同型別與範本會改動的值。
# 套用時要以 HTTPS 下載，所以保留 TLS 1.2 的 Client 與常用的套件；不開啟 FIPS，以免影響其他程式
param()
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$schannel = 'SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL'
$http = 'SYSTEM\CurrentControlSet\Services\HTTP\Parameters'

# 登錄的 cmdlet 會把機碼名稱中的 / 當成分隔，所以使用 .NET
function Set-Value {
    param([string]$Path, [string]$Name, [string]$Kind, [object]$Value)
    $key = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($Path)
    try { $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind) } finally { $key.Dispose() }
}

foreach ($side in 'Client', 'Server') {
    Set-Value "$schannel\Protocols\TLS 1.0\$side" 'Enabled' 'DWord' 1
    Set-Value "$schannel\Protocols\TLS 1.0\$side" 'DisabledByDefault' 'DWord' 0
}
Set-Value "$schannel\Protocols\TLS 1.2\Server" 'Enabled' 'DWord' 0
Set-Value "$schannel\Protocols\TLS 1.2\Server" 'DisabledByDefault' 'DWord' 1
Set-Value "$schannel\Ciphers\RC4 128/128" 'Enabled' 'DWord' 1
Set-Value "$schannel\Ciphers\RC4 128/128" 'provision=test' 'MultiString' ([string[]]@('b', 'a'))
# 空機碼：範本會在裡面寫入值，還原後必須仍是空的
[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey("$schannel\Protocols\TLS 1.1\Client").Dispose()

$suites = @(
    'TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256'
    'TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256'
    'TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384'
    'TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384'
    'TLS_RSA_WITH_NULL_SHA256'
)
Set-Value 'SOFTWARE\Policies\Microsoft\Cryptography\Configuration\SSL\00010002' 'Functions' 'String' ($suites -join ',')

# 本機清單只把第一個移到最後，內容不變
$local = 'SYSTEM\CurrentControlSet\Control\Cryptography\Configuration\Local\SSL\00010002'
$key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($local)
if ($null -eq $key) { throw "找不到 $local" }
try { $current = $key.GetValue('Functions') } finally { $key.Dispose() }
if ($current -isnot [string[]] -or $current.Length -lt 2) { throw '本機的 Functions 不是至少兩行的 MultiString' }
[string[]]$rotated = @($current[1..($current.Length - 1)]) + $current[0]
Set-Value $local 'Functions' 'MultiString' $rotated

Set-Value $http 'EnableAltSvc' 'DWord' 1
Set-Value $http 'EnableHttp3' 'DWord' 1
exit 0
