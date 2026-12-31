# 套用前改成非預設值：平衡計劃的六個值都不是 0，啟用的是高效能計劃
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$powercfg = Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
$balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
$highPerformance = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'

function Invoke-PowerCfg {
    param([string[]]$Arguments)
    $output = (& $script:powercfg @Arguments) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "powercfg $($Arguments -join ' ') 失敗，結束碼為 $LASTEXITCODE" }
    return $output
}

$video = '7516b95f-f776-4464-8c53-06167f40cc99'
$sleep = '238c9fa8-0aad-41ed-83f4-97be242c8f20'
$values = @(
    @($video, '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e', '660', '360'),
    @($sleep, '29f6c1db-86da-48c5-9fdb-f2b67b1f44da', '2100', '1020'),
    @($sleep, '9d7815a6-7ee4-497e-8888-515a05f02364', '14400', '5400')
)
foreach ($value in $values) {
    $subgroup, $setting, $ac, $dc = $value
    [void](Invoke-PowerCfg @('/setacvalueindex', $balanced, $subgroup, $setting, $ac))
    [void](Invoke-PowerCfg @('/setdcvalueindex', $balanced, $subgroup, $setting, $dc))
}

$active = $highPerformance
if ((Invoke-PowerCfg @('/list')) -notmatch $highPerformance) {
    # 沒有列出時由內建的範本複製一個（待確認）；新計劃的 GUID 由輸出讀取
    $copy = Invoke-PowerCfg @('/duplicatescheme', $highPerformance)
    $match = [regex]::Match($copy, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
    if (-not $match.Success) { throw '無法建立高效能計劃' }
    $active = $match.Value
}
[void](Invoke-PowerCfg @('/setactive', $active))
exit 0
