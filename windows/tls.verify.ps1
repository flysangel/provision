# 讀回 tls 的狀態；不改動系統，不使用共用區段。
# 以 .NET 讀登錄：登錄的 cmdlet 會把機碼名稱中的 / 當成分隔（例如 RC4 128/128）
param([ValidateSet('applied')][string]$Expect = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch { }

$schannel = 'SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL'
$http = 'SYSTEM\CurrentControlSet\Services\HTTP\Parameters'
$values = @(
    @{ Id = 'suites-policy'; Path = 'SOFTWARE\Policies\Microsoft\Cryptography\Configuration\SSL\00010002'; Name = 'Functions' }
    @{ Id = 'suites-local'; Path = 'SYSTEM\CurrentControlSet\Control\Cryptography\Configuration\Local\SSL\00010002'; Name = 'Functions' }
    @{ Id = 'fips'; Path = 'SYSTEM\CurrentControlSet\Control\Lsa\FipsAlgorithmPolicy'; Name = 'Enabled' }
    @{ Id = 'http-alt-svc'; Path = $http; Name = 'EnableAltSvc' }
    @{ Id = 'http-http3'; Path = $http; Name = 'EnableHttp3' }
)
$state = @{}
$root = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')

# 型別與內容；字串寫成 JSON，不會含換行，MultiString 保留順序
function Get-DataText {
    param([Microsoft.Win32.RegistryKey]$Key, [string]$Name)
    $value = $Key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
    $text = if ($value -is [byte[]]) {
        [Convert]::ToBase64String($value)
    } elseif ($value -is [string[]]) {
        '[' + (@($value | ForEach-Object { ConvertTo-Json -InputObject ([string]$_) -Compress }) -join ',') + ']'
    } elseif ($value -is [string]) {
        ConvertTo-Json -InputObject $value -Compress
    } else {
        [string]$value
    }
    return "$($Key.GetValueKind($Name)):$text"
}

# 機碼與值各一行；名稱逐段編碼，空白是 %20、= 是 %3D、名稱內的 / 是 %2F
function Read-SchannelKey {
    param([string]$Path, [string]$Label)
    $key = $root.OpenSubKey($Path)
    if ($null -eq $key) {
        $state["schannel.key:$Label/"] = 'missing'
        return
    }
    try {
        $state["schannel.key:$Label/"] = 'exists'
        foreach ($name in $key.GetValueNames()) {
            $state["schannel.value:$Label/:$([Uri]::EscapeDataString($name))"] = Get-DataText $key $name
        }
        foreach ($name in $key.GetSubKeyNames()) {
            Read-SchannelKey "$Path\$name" "$Label/$([Uri]::EscapeDataString($name))"
        }
    } finally {
        $key.Dispose()
    }
}

Read-SchannelKey $schannel ''

foreach ($item in $values) {
    $state["$($item.Id).value"] = 'missing'
    $path = $item.Path
    $key = $root.OpenSubKey($path)
    if ($null -ne $key -and $key.GetValueNames() -contains $item.Name) {
        $state["$($item.Id).value"] = Get-DataText $key $item.Name
    }
    # 最深的既有機碼，用來發現還原後留下的空機碼
    while ($null -eq $key) {
        $path = $path.Substring(0, $path.LastIndexOf('\'))
        $key = $root.OpenSubKey($path)
    }
    $key.Dispose()
    $state["$($item.Id).key"] = $path
}
$root.Dispose()

# 系統實際使用的順序；原則值改變後要重開機才會反映（待確認）
$state['suites-effective'] = @(Get-TlsCipherSuite -ErrorAction Stop | ForEach-Object { $_.Name }) -join ','

[string[]]$names = @($state.Keys)
[Array]::Sort($names, [StringComparer]::Ordinal)
foreach ($name in $names) { "state: $name=$($state[$name])" }

if ($Expect -eq 'applied') {
    $unmet = @()
    foreach ($side in 'Client', 'Server') {
        foreach ($protocol in 'SSL%202.0', 'SSL%203.0', 'TLS%201.0', 'TLS%201.1') {
            $name = "schannel.value:/Protocols/$protocol/$side/:Enabled"
            if ([string]$state[$name] -cne 'DWord:0') { $unmet += $name }
        }
        $name = "schannel.value:/Protocols/TLS%201.2/$side/:Enabled"
        if ([string]$state[$name] -cnotlike 'DWord:*' -or $state[$name] -ceq 'DWord:0') { $unmet += $name }
        $name = "schannel.value:/Protocols/TLS%201.2/$side/:DisabledByDefault"
        if ($state.ContainsKey($name) -and $state[$name] -cne 'DWord:0') { $unmet += $name }
    }
    # 範本的確切套件清單依系統不同，待實機量測後補上；目前只確認有設定且不含不安全的套件
    foreach ($name in 'suites-policy.value', 'suites-effective') {
        $suites = @([regex]::Matches($state[$name], 'TLS_[A-Za-z0-9_]+') | ForEach-Object { $_.Value })
        $weak = @($suites | Where-Object { $_ -match '_(?:NULL|RC4|3DES|DES|EXPORT[0-9]*)(?:_|$)' })
        if ($suites.Count -eq 0 -or $weak.Count -gt 0) { $unmet += $name }
    }
    if ($unmet.Count -gt 0) {
        [Console]::Error.WriteLine("不符合預期狀態：$($unmet -join ' ')")
        exit 1
    }
}
exit 0
