# provision:summary 安裝 7-Zip
# provision:reboot no
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end

# 目標版本；四行一起更換。案例 cases/windows/7zip.*.setup.ps1 以變數名稱替換這些值
$ProductVersion = '26.07'
$PackageUrl = 'https://github.com/ip7z/7zip/releases/download/26.07/7z2607-x64.msi'
$PackageSha256 = '0b3eed0aafd44d1a22052d84f487ab563fc05ba46260c3181436f2b9f4c3b82b'
$ProductCode = '{23170F69-40C1-2702-2607-000001000000}'

# 64 與 32 位元的安裝紀錄
$UninstallKeys = @(
    'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    'HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
)
$ProgramFile = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) '7-Zip\7z.exe'

# 目前狀態與動作（「本專案的」指代碼在 Get-ProvisionInstalled 內）：
#   目前狀態                               套用                還原
#   沒有 7-Zip                             安裝                不需移除
#   只有本專案的，已是目標版本             不改動              移除
#   只有本專案的，版本不同或檔案不符       移除後安裝          移除
#   有別的來源（不論本專案的是否還在）     略過                全部保留並說明
#   只有 7z.exe，沒有任何安裝紀錄          視為別的來源        視為別的來源
# 兩者並存時不移除本專案的：它們可能共用同一個目錄，移除會刪掉對方的檔案。

# ---- 目前狀態 ----

# 輸出每個 7-Zip 的安裝紀錄；EXE 安裝的 code 不是產品代碼
function Get-SevenZipProduct {
    foreach ($root in $script:UninstallKeys) {
        $key = Open-ProvisionKey $root
        if ($null -eq $key) { continue }
        try {
            foreach ($code in $key.GetSubKeyNames()) {
                $entry = $key.OpenSubKey($code)
                if ($null -eq $entry) { continue }
                try { $name = [string]$entry.GetValue('DisplayName') } finally { $entry.Dispose() }
                if ($name -match '\A7-Zip(\s|\z)') { [pscustomobject]@{ code = $code; name = $name } }
            }
        } finally {
            $key.Dispose()
        }
    }
}

# 檔案不存在時是空字串
function Get-SevenZipFileVersion {
    if (-not [IO.File]::Exists($script:ProgramFile)) { return '' }
    $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($script:ProgramFile)
    return '{0}.{1:00}' -f $info.FileMajorPart, $info.FileMinorPart
}

# 由本專案安裝，而且目前還在的
function Get-SevenZipOwned {
    $known = @(Get-ProvisionInstalled)
    Get-SevenZipProduct | Where-Object { $known -contains $_.code }
}

# 無法確認由本專案安裝的；每個輸出一個說明
function Get-SevenZipForeign {
    $known = @(Get-ProvisionInstalled)
    $products = @(Get-SevenZipProduct)
    $products | Where-Object { $known -notcontains $_.code } | ForEach-Object { $_.name }
    $fileVersion = Get-SevenZipFileVersion
    if ($products.Count -eq 0 -and $fileVersion) { "$script:ProgramFile（版本 $fileVersion，沒有安裝紀錄）" }
}

# ---- 安裝與移除 ----

function Invoke-SevenZipInstaller {
    param([string]$Label, [string[]]$Arguments, [int[]]$SuccessCodes)
    $result = Invoke-ProvisionCommand 'msiexec.exe' ($Arguments + @('/qn', '/norestart')) -SuccessCodes $SuccessCodes
    if ($result.ExitCode -eq 3010) {
        Write-ProvisionLine "需要重開機後才會生效：Windows Installer 回報${Label} 7-Zip 有部分改動要等重開機（結束碼 3010）"
    }
}

# 移除本專案安裝的，並立即更新登錄的記錄；之後安裝新版失敗時，不會誤認已移除的還在
function Remove-SevenZipOwned {
    foreach ($product in @(Get-SevenZipOwned)) {
        # 1605：沒有安裝這個產品
        Invoke-SevenZipInstaller '移除' @('/x', $product.code) @(0, 3010, 1605)
        if (@(Get-SevenZipOwned | Where-Object { $_.code -eq $product.code }).Count -gt 0) {
            Stop-Provision 1 "移除後仍有 $($product.name) 的安裝紀錄"
        }
        Set-ProvisionInstalled @(Get-ProvisionInstalled | Where-Object { $_ -ne $product.code })
    }
}

# 只在沒有別的來源、本專案的也已移除時呼叫，所以裝上的一定是這次安裝的
function Install-SevenZip {
    param([string]$Path)
    $failure = ''
    try {
        Invoke-SevenZipInstaller '安裝' @('/i', $Path, 'ALLUSERS=1') @(0, 3010)
    } catch {
        $failure = Get-ProvisionErrorText $_.Exception
    }
    # 回報失敗時仍可能已經裝上；這時也要記下，還原才會移除
    if (@(Get-SevenZipProduct | Where-Object { $_.code -eq $script:ProductCode }).Count -gt 0) {
        Set-ProvisionInstalled @($script:ProductCode)
    }
    if ($failure) { Stop-Provision 1 $failure }
}

Invoke-ProvisionItem -Name '7zip' -Action $Action -Version $Version `
    -SkipApply {
        $foreign = @(Get-SevenZipForeign)
        if ($foreign.Count -eq 0) { return }
        if (@(Get-ProvisionInstalled).Count -gt 0) {
            "本專案安裝 7-Zip 之後，機器上有了別的來源的 $($foreign -join '、')，不更換版本"
        } else {
            "機器已有 $($foreign -join '、')，不是由本專案安裝，不更換版本"
        }
    } `
    -ReadOriginal {
        # 有別的來源時已經略過，所以這裡一定是未安裝；仍記下實際讀到的內容
        $products = @(Get-SevenZipProduct)
        $fileVersion = Get-SevenZipFileVersion
        [ordered]@{
            installed = $products.Count -gt 0 -or $fileVersion -ne ''
            version   = $fileVersion
            source    = @($products | ForEach-Object { $_.code }) -join ' '
        }
    } `
    -TestApplied {
        $owned = @(Get-SevenZipOwned)
        $owned | Where-Object { $_.code -ne $script:ProductCode } | ForEach-Object { "仍安裝著 $($_.name)" }
        if (@($owned | Where-Object { $_.code -eq $script:ProductCode }).Count -eq 0) {
            "沒有安裝 7-Zip $script:ProductVersion"
        }
        $fileVersion = Get-SevenZipFileVersion
        if (-not $fileVersion) {
            "沒有 $script:ProgramFile"
        } elseif ($fileVersion -ne $script:ProductVersion) {
            "$script:ProgramFile 的版本是 $fileVersion"
        }
    } `
    -Prepare {
        # 移除舊版之前先取得新版，下載失敗或校驗碼不符時舊版不受影響
        Get-ProvisionDownload -Url $script:PackageUrl -Sha256 $script:PackageSha256 -Name '7zip.msi'
    } `
    -Apply {
        param($original, $prepared)
        Remove-SevenZipOwned
        Install-SevenZip $prepared
    } `
    -Restore {
        param($original, $isDefault)
        $foreign = @(Get-SevenZipForeign)
        if ($foreign.Count -gt 0) {
            Write-ProvisionLine "保留 $($foreign -join '、')：無法確認是由本專案安裝"
            foreach ($product in @(Get-SevenZipOwned)) {
                Write-ProvisionLine "也保留本專案安裝的 $($product.name)：它可能與別的來源共用檔案，不需要時請自行移除"
            }
            return
        }
        Remove-SevenZipOwned
        if (Get-SevenZipFileVersion) { Stop-Provision 1 "移除後 $script:ProgramFile 仍存在" }
    } `
    -TestRestored {
        param($original, $isDefault)
        # 與 Restore 一致：有別的來源時全部保留，不算不符
        if (@(Get-SevenZipForeign).Count -gt 0) { return }
        Get-SevenZipOwned | ForEach-Object { "仍安裝著 $($_.name)" }
    } `
    -GetDefault {
        param($platform)
        # 7-Zip 不是 Windows 內建的軟體，每個系統的預設值都是未安裝，不需要量測。
        # 實際只移除登錄記為由本專案安裝的，不會因為使用預設值而移除別的來源
        [ordered]@{ installed = $false; version = ''; source = '' }
    }
