# Contract: Windows 腳本的擴充

在 [006 的腳本契約](../../006-windows-system-settings/contracts/scripts.md) 上增加下列內容；取得方式、執行順序、版本、輸出格式與結束碼不變。

## 用法

```text
<項目>.ps1 [apply|restore] [-Version <版本>]
remote-desktop-status.ps1 [-Version <版本>]
```

- 新的 `<項目>`：`logon-settings`、`accounts`、`hide-shutdown`、`termwrap`、`rds-host`，也可用於 `provision.ps1 -Only`。
- 整批執行時 `termwrap` 與 `rds-host` 的旗標預設關閉；以 `-Only` 或修改整包的 `flags.json` 開啟，還原時也一樣。

## 環境變數

| 變數 | 使用的腳本 | 規則 |
|---|---|---|
| `PROVISION_ACCOUNTS` | `accounts` | 帳號清單，格式見 [data-model.md](../data-model.md#帳號清單)；沒有設定或空字串時只建立 `bigred` |
| `PROVISION_<帳號>_PASSWORD` | `accounts` | 該帳號的密碼，例如 `PROVISION_BIGRED_PASSWORD`；空字串，或帳號不在清單內，都是錯誤 |
| `PROVISION_LOGON_SETTINGS` | `logon-settings` | 逗號分隔的 `this-pc`、`file-extensions`、`taskbar-thumbnails`；沒有設定或空字串時是全部 |
| `PROVISION_TERMWRAP_ACCEPT_RISK` | `termwrap` | 只有 `yes` 表示已知道授權風險並確認；每次套用都要帶入 |
| `PROVISION_RDS_LICENSING_MODE` | `rds-host` | `per-device` 或 `per-user`；要與下一項一起帶入 |
| `PROVISION_RDS_LICENSE_SERVERS` | `rds-host` | 逗號分隔的主機名稱或 IP |
| `PROVISION_RDS_MULTIPLE_SESSIONS` | `rds-host` | `allow` 或 `deny` |
| `PROVISION_NOTICE_FILE` | 內部使用 | `provision.ps1` 設定；項目把結尾的提醒寫入這個檔案 |

- 值不正確時在改動系統前以 2 停止。訊息 MUST NOT 印出密碼變數的值。
- `PROVISION_RDS_*` 是空字串時視為沒有帶入。還原時不讀取這些變數。

設定密碼的例子，值不會出現在命令列：

```powershell
$env:PROVISION_BIGRED_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host -AsSecureString)).Password
powershell.exe -NoProfile -ExecutionPolicy Bypass -File accounts.ps1 apply
Remove-Item Env:PROVISION_BIGRED_PASSWORD
```

使用說明 MUST 使用這種寫法，不得把密碼寫在指令中。它是使用者自己執行的指令；本專案的腳本仍 MUST NOT 等待輸入。

## 停止的條件

都在改動系統之前判斷：

| 腳本 | 條件 | 結束碼 |
|---|---|---|
| `accounts` 套用 | 清單格式錯誤、群組不存在（指出第幾筆）、密碼變數不正確 | 2 |
| `accounts` 套用 | 密碼不符合規則、既有帳號已停用、群組原則禁止遠端桌面 | 1 |
| `accounts` 還原 | 會刪掉目前登入的帳號，或沒有剩下可用的管理帳號 | 1 |
| `termwrap` 套用 | Windows Server：指向 `rds-host` | 3 |
| `termwrap` 套用 | 沒有確認風險；印出風險與確認方式 | 1 |
| `termwrap` 套用 | 下載失敗、校驗碼不符，或 `ServiceDll` 已被其他軟體改過 | 1 |
| `rds-host` 套用 | Windows 10／11：指向 `termwrap` | 3 |
| `rds-host` 套用 | 授權設定不正確，或只帶入其中一個 | 2 |

少數密碼規則只有 Windows 能判斷；建立時才被拒絕的，該帳號不會留下，已完成的其他帳號保留，可再次套用或還原。

`termwrap` 的檢查順序是系統、風險、是否已生效。沒有確認風險時，即使已安裝也停止。

## 結尾的提醒

單獨執行時在結果行之後；整批執行時在全部結果與錯誤之後，是 stdout 的最後內容。失敗時也要印出已成立的提醒。

```text
提醒：帳號 bigred 使用公開的預設密碼，請立即更改
提醒：沒有設定 RDS 授權伺服器；需要 RDS CAL，寬限期是 120 天，到期後會拒絕連線
```

每個使用公開預設密碼的帳號各一行。沒有需要提醒的事時不輸出。

登入時的提醒同時寫中文與英文，內容是目前使用公開的預設密碼，以及更改的方式。

- 英文 MUST 含 `public default password`。
- 小程式 `password-reminder.ps1` 沒有參數時以 `msg.exe` 在自己的工作階段顯示視窗；`-Terminal` 時只寫到標準輸出（SSH）。
- 機器層級沒有自己的紀錄（不在清單中）時不做任何事。小程式一律以 0 結束，不影響登入。

## 重開機

`rds-host` 套用或還原而有改動時，結尾印出「需要重開機後才會生效」。其他新項目不需要重開機；
`logon-settings` 與 `hide-shutdown` 另外說明下一次登入時生效。

## 選單

- 新項目依系統列出。勾選 `termwrap` 並選擇套用時，網頁 MUST 顯示授權風險與確認方塊。
- 沒有確認時，產生的指令不含 `termwrap`，並顯示「termwrap：略過（沒有確認授權風險）」；沒有其他項目時不產生指令。
- 確認後的指令只在執行期間設定 `PROVISION_TERMWRAP_ACCEPT_RISK`，結束或失敗都移除。
- 還原不需要確認。選單不提供輸入密碼的欄位，只說明要先設定環境變數。

## `remote-desktop-status.ps1`

需要系統管理員權限，不改動系統。每項一行，名稱固定：

| 系統 | 輸出的項目 |
|---|---|
| 全部 | `遠端桌面服務`、`遠端桌面` |
| Windows 10／11 | `TermWrap 安裝`、`TermWrap 檔案`、`TermWrap 生效` |
| Windows Server | `工作階段主機角色`、`授權模式`、`授權伺服器`、`同一使用者多個工作階段` |

```text
遠端桌面服務：執行中
TermWrap 檔案：遺失（TermWrap.dll）
TermWrap 生效：否（目前的 Windows 不支援，或還沒有重新啟動服務）
```

值的開頭固定：服務是 `執行中`、`已停止`；遠端桌面是 `已開啟`、`已關閉`；安裝與角色是 `是`、`否`（角色另有 `等待重開機`）；檔案是 `完整`、`遺失`、`內容不符`、`沒有安裝`；
生效是 `是`、`否`、`無法確認`。讀出全部項目時以 0 結束；任何一項無法讀取時，仍印出其他項目並以 1 結束。

## 撰寫腳本的約定

- `accounts`、`termwrap`、`rds-host`、`remote-desktop-status` 在共用區段之後另有一段，由 `tools embed` 寫入，不手動修改：

  ```powershell
  # provision:common end
  # provision:remote-desktop begin
  # provision:remote-desktop end
  ```

- `remote-desktop-status` 的檔頭 `reboot` 是 `no`，`param` 是 `param([string]$Version = '')`。
- 006 的「不寫入目前使用者的設定」不變。寫入 `HKCU` 的只有放到目標機器、由登入的使用者執行的小程式。
- 驗證腳本 MUST NOT 輸出密碼、密碼變更時間或工作階段編號。
