# 還原後把平衡計劃的六個值改成別的值
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$powercfg = Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
$balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
$video = '7516b95f-f776-4464-8c53-06167f40cc99'
$sleep = '238c9fa8-0aad-41ed-83f4-97be242c8f20'
$values = @(
    @($video, '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e', '420', '240'),
    @($sleep, '29f6c1db-86da-48c5-9fdb-f2b67b1f44da', '1500', '840'),
    @($sleep, '9d7815a6-7ee4-497e-8888-515a05f02364', '7200', '3600')
)
foreach ($value in $values) {
    $subgroup, $setting, $ac, $dc = $value
    foreach ($arguments in @(@('/setacvalueindex', $ac), @('/setdcvalueindex', $dc))) {
        & $powercfg $arguments[0] $balanced $subgroup $setting $arguments[1]
        if ($LASTEXITCODE -ne 0) { throw "powercfg $($arguments[0]) 失敗，結束碼為 $LASTEXITCODE" }
    }
}
& $powercfg /setactive $balanced
if ($LASTEXITCODE -ne 0) { throw "powercfg /setactive 失敗，結束碼為 $LASTEXITCODE" }
exit 0
