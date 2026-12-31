# provision:summary 檢查多人同時使用遠端桌面的狀態
# provision:reboot no
param([string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end
# provision:remote-desktop begin
# provision:remote-desktop end

# 只讀取狀態，不改動系統。每項一行「名稱：值」，名稱與值的開頭固定（contracts/scripts.md「remote-desktop-status.ps1」）。
# 沒有安裝是正常狀態，以 0 結束；任何一項不能確定時仍印出其他項目，最後以 1 結束

# 不能確定的項目與原因
$StatusProblems = [Collections.ArrayList]::new()

# 印出同一次讀取得到的項目；Read 依 Names 的順序各輸出一個字串。讀取失敗時這些項目都是「無法確認」
function Write-StatusGroup {
    param([string[]]$Names, [scriptblock]$Read)
    try {
        $values = @(& $Read)
        if ($values.Count -ne $Names.Count) { throw '讀到的項目數不正確' }
    } catch {
        [void]$script:StatusProblems.Add("$($Names -join '、')：$(Get-ProvisionErrorText $_.Exception)")
        $values = @($Names | ForEach-Object { '無法確認' })
    }
    for ($index = 0; $index -lt $Names.Count; $index++) {
        Write-ProvisionLine "$($Names[$index])：$($values[$index])"
    }
}

function Write-StatusCommon {
    Write-StatusGroup @('遠端桌面服務') {
        if (Test-ProvisionTermServiceRunning) { '執行中' } else { '已停止' }
    }
    Write-StatusGroup @('遠端桌面') {
        if (Test-ProvisionRemoteDesktopDenied) {
            '已關閉（群組原則禁止）'
        } elseif (Test-ProvisionRemoteDesktopOpen (Get-ProvisionRemoteDesktopOriginal)) {
            '已開啟'
        } else {
            '已關閉'
        }
    }
}

function Write-StatusTermWrap {
    Write-StatusGroup @('TermWrap 安裝', 'TermWrap 檔案', 'TermWrap 生效') {
        $state = Get-ProvisionTermWrapState
        if (-not $state.Installed) {
            '否'
        } elseif ($state.Configured) {
            '是'
        } else {
            '是（遠端桌面服務沒有設定使用它）'
        }
        $files = @($state.BadFiles)
        if ($files.Count -gt 0) { "$($state.Files)（$($files -join '、')）" } else { $state.Files }
        if ($state.Active -ceq '是') { '是' } else { "$($state.Active)（$($state.Reason)）" }
        # 「無法確認」表示檢查沒有得到結果，不能以 0 結束
        if ($state.Active -ceq '無法確認') { [void]$script:StatusProblems.Add("TermWrap 生效：$($state.Reason)") }
    }
}

function Write-StatusSessionHost {
    Write-StatusGroup @('工作階段主機角色', '授權模式', '授權伺服器', '同一使用者多個工作階段') {
        $state = Get-ProvisionSessionHostState
        $state.Role
        $state.LicensingMode
        $servers = @($state.LicenseServers)
        if ($servers.Count -gt 0) { $servers -join '、' } else { '沒有設定' }
        $state.MultipleSessions
    }
}

Invoke-ProvisionMain {
    $run = Initialize-ProvisionRun -Name 'remote-desktop-status' -Version $script:Version
    Write-StatusCommon
    if ($run.Platform -clike 'windows-server-*') { Write-StatusSessionHost } else { Write-StatusTermWrap }
    if ($script:StatusProblems.Count -gt 0) {
        Stop-Provision 1 "有項目無法確認：$($script:StatusProblems -join '；')"
    }
}
