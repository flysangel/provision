# Data Model: Windows 系統設定

全部資料都是檔案或登錄值。決定的理由見 [research.md](./research.md)。發佈版本與實測紀錄沿用 [001 的資料模型](../001-access-release-verify/data-model.md)。

## 支援的系統

清單內嵌在每支腳本的共用區段；`tools/windows-platforms.json` 的識別字 MUST 與它一致。三個條件都符合才支援，且 MUST 是 x64。

| 識別字 | 組建編號 | `InstallationType` | 接受的 `EditionID` |
|---|---|---|---|
| `windows-server-2022` | 20348 | `Server` | `ServerStandard`、`ServerDatacenter`、`ServerStandardEval`、`ServerDatacenterEval` |
| `windows-server-2025` | 26100 | `Server` | 同上 |
| `windows-10-22h2` | 19045 | `Client` | `Professional`、`Enterprise`、`Education`、`EnterpriseEval` |
| `windows-11-24h2` | 26100 | `Client` | 同上 |

`Eval` 版次只為驗證映像而接受。2026-12-31 建立底層時核對過四個評估版的實際值，都與上表相符。

## 設定項目

位置：`windows/<名稱>.ps1`，與 `windows/<名稱>.verify.ps1` 成對。名稱符合 `[a-z0-9][a-z0-9-]*`。

| 欄位 | 來源 | 規則 |
|---|---|---|
| 說明 | 檔頭 `summary` | 必填，一行，不含 tab |
| 需要重開機 | 檔頭 `reboot` | `yes` 或 `no` |
| 旗標 | `windows/flags.json` | 名稱對應到 `true` 或 `false`；發佈的內容全部是 `true` |
| 選單項目 | `windows/menu.json` | 名稱、說明、可用的系統；陣列順序就是套用順序 |

套用順序：`7zip`、`system-tweaks`、`tls`、`ipv6`、`power`、`openssh`、`windows-update`。還原順序相反。
每個項目 MUST 同時有旗標、選單項目、腳本、驗證腳本與案例檔。`RDPMultiSession` MUST NOT 出現在任何一處。

## 設定項目的預期狀態

驗證腳本逐項讀回下列狀態。「原值」是套用前要記錄的內容；登錄值都要記錄是否存在、型別與內容。

| 項目 | 套用後的狀態 | 原值 | 重開機 |
|---|---|---|---|
| `7zip` | 已安裝 26.07 x64，`7z.exe` 存在且版本相符；原本就有別的來源時狀態不變 | 是否已安裝、版本、來源 | no |
| `system-tweaks` | 見下表 | 下表的每個值 | yes |
| `tls` | SSL 2.0、SSL 3.0、TLS 1.0、TLS 1.1 的 Client 與 Server 都是 `Enabled=0`；TLS 1.2 啟用；加密套件順序是範本的內容 | 下列五處登錄位置 | yes |
| `ipv6` | 執行當時存在的網卡，`ms_tcpip6` 都停用 | 每張網卡的 GUID 與是否啟用 | no |
| `power` | 啟用的計劃是 `381b4222-f694-41f0-9685-ff5bb260df2e`；顯示、睡眠、休眠逾時的插電與電池值都是 0 | 啟用的計劃、平衡計劃的六個值 | no |
| `openssh` | Client 與 Server 都已安裝；`sshd` 自動啟動且執行中；規則 `provision-openssh-22` 啟用、所有設定檔、TCP 22 | 兩個能力是否安裝、`sshd` 的啟動類型與狀態、規則是否存在 | yes |
| `windows-update` | `AU\NoAutoUpdate` 為 1；四個 WSUS 值不存在 | 五個值 | yes |

`openssh` 與 `windows-update` 不需重開機才生效；標為 `yes` 是為了驗證重開機後仍有效（US1-8、US1-11），腳本結尾 MUST NOT 要求使用者重開機。

### `system-tweaks`

| 步驟 | 位置與值 |
|---|---|
| 最近新增的應用程式 | `HKLM\SOFTWARE\Policies\Microsoft\Windows\Explorer`：`HideRecentlyAddedApps`=1（DWORD） |
| 最近使用的文件 | 同一位置 `HideRecentJumplists`=1；`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer`：`NoRecentDocsHistory`=1（實測有效，見 research.md R5） |
| OneDrive 側邊欄 | `HKLM\SOFTWARE\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}` 與 `Wow6432Node` 的同一項：`System.IsPinnedToNameSpaceTree`=0 |
| 休眠 | `HKLM\SYSTEM\CurrentControlSet\Control\Power`：`HibernateEnabled`=0，且沒有 `hiberfil.sys`；不支援休眠時略過 |
| pagefile | `HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management`：`PagingFiles` 只有一行「`C:\pagefile.sys 128 512`」；系統磁碟不是 C 時用實際的磁碟。重開機後另讀實際使用的檔案與大小 |

### `tls` 的原值範圍

1. `HKLM\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL` 整個子樹
2. `HKLM\SOFTWARE\Policies\Microsoft\Cryptography\Configuration\SSL\00010002`：`Functions`
3. `HKLM\SYSTEM\CurrentControlSet\Control\Cryptography\Configuration\Local\SSL\00010002`：`Functions`
4. `HKLM\SYSTEM\CurrentControlSet\Control\Lsa\FipsAlgorithmPolicy`：`Enabled`
5. `HKLM\SYSTEM\CurrentControlSet\Services\HTTP\Parameters`：`EnableAltSvc`、`EnableHttp3`

### 記錄遺失時的預設值

每個系統版本一份，2026-12-31 由乾淨的 VM 量測後內嵌在各腳本；`record-lost` 案例會與套用前的狀態比對。自動更新的五個值都不存在；IPv6 全部啟用。
軟體與能力只有在登錄記為由本專案安裝時才移除。

## 原值記錄

檔案：`%ProgramData%\provision\state\<項目>.json`，UTF-8。

| 欄位 | 規則 |
|---|---|
| `schema` | 目前為 1 |
| `item` | 項目名稱，MUST 與檔名相同 |
| `platform` | 系統識別字 |
| `recorded_at` | UTC，ISO 8601 |
| `original` | 該項目的原值，格式由項目決定 |

登錄：`HKLM\SOFTWARE\provision\<項目>`。

| 值 | 規則 |
|---|---|
| `Status` | `applying`、`applied` 或 `restored` |
| `RecordSha256` | 記錄檔的 SHA-256 |
| `Installed` | 由本專案安裝的產品代碼或能力名稱，可為空；型別是 `REG_MULTI_SZ`，因為 `openssh` 可能有兩個。`ipv6` 用它記下原值記錄之後才加入、由本專案停用的網卡 GUID：原值不能重寫（FR-015），還原時仍要能啟用它們 |
| `Version` | 套用時的 provision 版本 |
| `Template` | 只有 `tls` 使用：執行範本後的識別內容（research.md R6）；還原時刪除 |

記錄 MUST NOT 含密碼或金鑰。**記錄有效**：檔案存在、能解析、`item` 相符，且雜湊等於 `RecordSha256`。

### 狀態轉換

| 目前狀態 | 套用 | 還原 |
|---|---|---|
| 登錄與記錄檔都沒有 | 記錄原值 → `applying` → 改動 → `applied` | 略過 |
| `restored` | 重新記錄原值，之後同上 | 略過 |
| `applying` 或 `applied`，記錄有效 | 不改原值；補做未達成的部分 → `applied` | 設回原值 → 讀回 → `restored` |
| `applying` 或 `applied`，記錄無效 | 警告；不重寫記錄；補做 → `applied` | 用預設值並說明 → `restored` |
| 登錄沒有，但有記錄檔 | 視為套用過、記錄無效 | 用預設值並說明；不移除軟體 → `restored` |

- 記錄原值後、設為 `applying` 之前中斷：此時還沒有改動系統，但會落在最後一列。為避免誤用預設值，記錄檔先以 `.pending` 結尾寫入，
  設為 `applying` 後才改名；只有 `.pending` 而登錄沒有狀態時，視為從未套用並重新記錄。登錄是 `applying` 而只有 `.pending` 時，完成改名後繼續。
- `restored` 時刪除記錄檔。還原中途失敗時保留 `applied` 與記錄，可以再次還原。
- `7zip` 原本就由別的來源安裝時，不建立狀態，套用與還原都略過。
- 已達成預期狀態且沒有改動時，套用仍 MUST 記錄原值，但輸出「略過」。

## 執行結果

每個項目執行後是 `成功`、`略過` 或 `失敗` 其中一種，後兩者 MUST 有原因。整批執行時由結果檔傳回；沒有結果檔或結束碼不是 0 就是失敗。

## 下載的整包

目前目錄的 `provision-windows/`：`provision.ps1`、`menu.ps1`、七支設定腳本、`flags.json`、`menu.json`、`VERSION`、`SHA256SUMS`。
不含驗證腳本與 `lib/common.ps1`。舊複本的規則與 001 的「下載的整組」相同。

## 實測用的資料

- `tools/windows-platforms.json`：每個系統的映像名稱、ISO 的 `sha256`（沒有量測前為 `null`）、大小、韌體（`bios` 或 `uefi-tpm`）、評估天數、實測的版次。
- `cases/windows/<名稱>.json`，以及同名案例的 `.setup.ps1` 與 `.change.ps1`：見 [contracts/test-cases.md](./contracts/test-cases.md)。
- `records/windows/<名稱>/vm--<系統>.json`：欄位與 001 相同；`script` 為 `windows/<名稱>.ps1`，`image` 為 ISO 的 SHA-256。
  只有該系統的全部案例都通過時才是 `pass`。

## 內容指紋

算法與 001 相同：檔案依路徑排序後，計算「SHA-256 與路徑」清單的 SHA-256。

| 腳本 | 輸入的檔案 |
|---|---|
| 設定項目 | 腳本、驗證腳本、案例檔，以及案例的 `.setup.ps1` 與 `.change.ps1` |
| `provision.ps1` | 自己的上列檔案，加上全部設定腳本、`flags.json`、`menu.json` |
| `menu.ps1` | 自己的上列檔案，加上 `provision.ps1` 的全部輸入 |
