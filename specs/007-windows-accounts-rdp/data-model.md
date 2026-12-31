# Data Model: Windows 帳號、遠端桌面與登入設定

決定的理由見 [research.md](./research.md)。支援的系統、原值記錄、狀態轉換、執行結果與指紋沿用
[006 的資料模型](../006-windows-system-settings/data-model.md)；這裡只寫增加與不同的部分。

## 設定項目

| 項目 | 適用的系統 | 旗標 | 重開機 |
|---|---|---|---|
| `logon-settings` | 全部 | `true` | no |
| `accounts` | 全部 | `true` | no |
| `hide-shutdown` | 全部 | `true` | no |
| `termwrap` | `windows-10-22h2`、`windows-11-24h2` | `false` | no |
| `rds-host` | `windows-server-2022`、`windows-server-2025` | `false` | yes |

套用順序是 006 的七項之後接上表的順序，還原相反。`remote-desktop-status` 是入口，不在旗標與選單內。

## 帳號清單

`PROVISION_ACCOUNTS`：UTF-8 的 JSON 陣列，1 到 50 筆。

```json
[
  {"name": "alice", "groups": ["S-1-5-32-544"]},
  {"name": "bob", "groups": []}
]
```

| 欄位 | 規則 |
|---|---|
| `name` | 必填；符合 `[A-Za-z0-9][A-Za-z0-9._-]{0,19}`，結尾不是 `.`；不分大小寫不得重複；不得與本機群組或電腦同名 |
| `groups` | 必填，可為空；每筆是既有本機群組的名稱或 SID，不得重複。Remote Desktop Users 一律加入，不必列出 |

不認得的欄位（包含任何密碼欄位）是錯誤。錯誤訊息寫明第幾筆與欄位，MUST NOT 印出不認得的欄位的值。沒有設定時等於 `bigred` 加上 `S-1-5-32-544`。

### 帳號的狀態

| 目前 | 套用 | 還原 |
|---|---|---|
| 不存在 | 建立、加入群組、記下 SID | （由本專案建立）刪除，保留使用者設定檔的目錄 |
| 已存在且啟用 | 補上缺少的群組並記下；帶入密碼時重設 | 只移除由本專案加入的群組 |
| 已存在但停用 | 在改動前停止 | — |

`Installed` 的內容，每行一筆：`account:<SID>` 或 `member:<帳號 SID>:<群組 SID>`。原值記錄只有遠端桌面與 `AutoRun` 的原值。
記錄 MUST NOT 含密碼或密碼的雜湊。

## 密碼狀態

公開預設值是 `Provision-2026`。

| 位置 | 內容 | 權限 |
|---|---|---|
| `HKLM\SOFTWARE\provision-password\<SID>` | `Checked`：密碼變更時間的 ticks（字串）；`IsDefault`：0 或 1 | SYSTEM 與 Administrators 可寫；該帳號可讀 |
| `HKCU\Software\provision` | `PasswordChecked`、`PasswordIsDefault`，意義相同；`RemindedAt`：最後一次顯示提醒的 UTC 時間（字串 ticks） | 使用者自己 |

`RemindedAt` 只供查核與實測：每次真的顯示提醒（視窗或 SSH）才更新，沒有提醒時不建立也不更新。

判斷的順序，第一個成立的就是結果：

1. 目前的變更時間等於機器層級的 `Checked`：用它的 `IsDefault`。
2. 等於使用者層級的 `PasswordChecked`：用它的 `PasswordIsDefault`。
3. 鎖定門檻是 1 到 4，或讀不到門檻：不是預設值。
4. 驗證一次並記下結果。帳號限制造成的失敗（例如登入時段），但 Windows 已確認密碼正確時，視為是預設值。

| 事件 | 結果 |
|---|---|
| 沒有帶入密碼而建立帳號，或帶入的值等於公開預設值 | `IsDefault` 為 1，結尾與每次登入都提醒 |
| 帶入其他值 | `IsDefault` 為 0 |
| 使用者更改密碼 | 變更時間不同，下次登入時重新判斷 |

## 登入設定

| 識別字 | `HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced` 的值 | 元件的 GUID |
|---|---|---|
| `this-pc` | `LaunchTo`=1（DWORD） | `{2FDCCDF9-C0F4-43A9-808F-C789B0DAC471}` |
| `file-extensions` | `HideFileExt`=0（DWORD） | `{6EE02589-2DEB-44FE-9DF2-169A690C449C}` |
| `taskbar-thumbnails` | `ExtendedUIHoverTime`=2147483647（DWORD；實測見 research.md R6） | `{026A6294-EE25-4469-A680-CAAC0267C582}` |

GUID 已固定，之後 MUST NOT 改變。元件的欄位：預設值（說明）、`StubPath`、`Version`（固定為 `1`）、`IsInstalled`=1。
已註冊的項目再次以較少的項目套用時，沒有列出的項目 MUST 移除註冊。

## 各項目的預期狀態

| 項目 | 套用後的狀態 | 原值 |
|---|---|---|
| `logon-settings` | 指定的元件存在且內容相符；其他元件不存在；小程式存在 | 三個元件是否存在與內容 |
| `accounts` | 帳號存在且啟用、群組齊全；遠端桌面已開啟；提醒的工作、小程式與 `AutoRun` 存在；帶入的密碼已設定 | `fDenyTSConnections`、`AutoRun` |
| `hide-shutdown` | `Policies\Explorer` 的 `NoClose` 為 1（備案見 research.md R7） | 該值 |
| `termwrap` | 遠端桌面已開啟；已生效的三個條件都成立 | `fDenyTSConnections`、`TermService` 的 `ServiceDll`、服務類型與狀態、磁碟上 `termsrv.dll` 的 SHA-256 |
| `rds-host` | 角色已安裝（可等待重開機）；遠端桌面已開啟；帶入的設定相符 | `fDenyTSConnections`、`LicensingMode`、`LicenseServers`、`fSingleSessionPerUser` |

- 遠端桌面已開啟：`HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server` 的 `fDenyTSConnections` 為 0、`TermService` 執行中，且規則 `provision-rdp-<項目>` 正確。
- `rds-host` 新增的功能名稱記在 `Installed`。
- 記錄遺失時的預設值在實作時由四個底層量測後內嵌；帳號、角色與檔案只依 `Installed` 與固定的目錄處理。
- `termwrap` 套用失敗並設回後，狀態是 `restored`，不是 `applying`。設回也失敗時保留 `applying` 與記錄，可再次還原。
- 記下的 `termsrv.dll` 雜湊只用於核對與說明；Windows 更新在期間換掉它時，還原不算失敗。

## TermWrap 的固定值

查證並自行量測（2026-12-31）：

| 檔案 | 大小 | SHA-256 |
|---|---|---|
| `https://github.com/llccd/TermWrap/releases/download/v0.7/TermWrap-0.7.zip` | 482,835 | `096cc075e4d2ebbf2587f19d5e9a3003181e1d3ae44c514e0532ba222f82afc4` |
| zip 內的 `x64/TermWrap.dll` | 16,896 | `0d213d44a0fe0e6d174d81d7d986c29d306466f460e429b1b946d994f562a2d4` |
| zip 內的 `x64/Zydis.dll` | 635,904 | `afbdbaf38b8f2789731ab83700b1f4f0095056c3f073288cfe773a103ddbdf81` |

生效時寫入的位元組（查證：v0.7 的 `DefPolicyPatch`，x64），符合任一組，且位置在磁碟上的內容不同：

- `B8 00 01 00 00 89 81 38 06 00 00 90` 或 `B8 00 01 00 00 89 87 38 06 00 00 90`
- `BF 00 01 00 00 89 B9 38 06 00 00 90 90 90`
- `C7 87 38 06 00 00 00 01 00 00 EB`

## 目標機器上的檔案

`%ProgramFiles%\provision\`：`password-reminder.ps1`、`password-reminder.cmd`、`logon-settings.ps1`、`termwrap\`。
只有 SYSTEM 與 Administrators 可寫，一般使用者可讀取與執行。各項目還原時只刪除自己的檔案，目錄空了才刪除。

## 實測用的資料

- 案例檔增加 `steps` 流程與 `environment` 欄位，見 [contracts/test-cases.md](./contracts/test-cases.md)。紀錄的 `schema` 與欄位不變。
- `accounts`、`termwrap`、`rds-host` 與 `remote-desktop-status` 的指紋不另外列出 `remote-desktop.ps1`，因為它已內嵌在腳本內。
- `steps` 使用的 `.ps1` 都列入該項目的指紋。`remote-desktop-status` 的指紋只有自己的檔案。
