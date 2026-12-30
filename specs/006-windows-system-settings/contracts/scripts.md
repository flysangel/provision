# Contract: Windows 腳本

使用者：下游 `infra`、手動執行的人，以及撰寫 006、007 腳本的維護者。

## 取得腳本

| 情況 | 網址 |
|---|---|
| 指定版本 | `https://github.com/flysangel/provision/releases/download/v<版本>/<名稱>.ps1` |
| 最新的已發佈版本 | `https://github.com/flysangel/provision/releases/latest/download/<名稱>.ps1` |

指定版本時，執行仍 MUST 帶 `-Version`；腳本不會從下載網址推得版本。以系統管理員或 SYSTEM 執行，例如：

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -UseBasicParsing -Uri https://github.com/flysangel/provision/releases/download/v0.2.0/openssh.ps1 -OutFile openssh.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File openssh.ps1 apply -Version 0.2.0
```

`0.2.0` 是示例版本。

## 用法

```text
<項目>.ps1 [apply|restore] [-Version <版本>]
provision.ps1 <apply|restore> [-Only <項目,項目>] [-Version <版本>]
provision.ps1 download [-Version <版本>] [-Force]
menu.ps1 [-Version <版本>]
```

- `<項目>` 是 `7zip`、`system-tweaks`、`tls`、`ipv6`、`power`、`openssh`、`windows-update`。省略動作時為 `apply`。
- 版本接受 `X.Y.Z` 或 `vX.Y.Z`。沒有 `-Version` 時用 `PROVISION_VERSION`；空字串視為沒有指定。
- `-Only` 只執行列出的項目，不看旗標；順序仍依 `menu.json`。不認得的項目是用法錯誤，不執行任何項目。
- 沒有 `-Only` 時依 `flags.json`，套用與還原使用同一份。
- 只供測試的環境變數：`PROVISION_RELEASE_URL`、`PROVISION_RAW_URL`，意義與 001 相同。

## 單支腳本的行為順序

1. 解析參數。
2. 檢查 64 位元、系統版本與版次、系統管理員權限；不符就停止。
3. 決定一次版本，取得該版的 `SHA256SUMS`，印出版本行。
4. 自己的內容與該版不同時，下載該版的同一支腳本，比對後以同一個版本執行它，並傳回它的結束碼。
5. 套用或還原，讀回狀態，印出結果。

到步驟 4 結束為止 MUST NOT 改動系統設定，只可使用暫存目錄；暫存目錄只允許 SYSTEM 與 Administrators 寫入，結束時刪除。
同一目錄有整包的 `VERSION` 與 `SHA256SUMS` 時，步驟 3 沿用它的版本，不連網；此時指定不同的版本 MUST 停止。
腳本 MUST NOT 因為沒有這兩個檔案而失敗。由 `provision.ps1` 啟動時沿用整批的版本，不再印版本行。

## 輸出與結束碼

```text
provision 版本：0.2.0（指定）
provision 版本：0.2.0（自動選）
成功：<訊息>
略過：<原因>
需要重開機後才會生效：<內容>
錯誤：<原因>
```

版本行每趟只印一次。錯誤寫到 stderr，其他寫到 stdout。輸出 MUST NOT 含密碼或金鑰。

| 結束碼 | 意義 |
|---|---|
| 0 | 成功或略過 |
| 1 | 套用、還原或整批中有項目失敗；沒有系統管理員權限；選單沒有圖形介面 |
| 2 | 用法或版本格式錯誤 |
| 3 | 不支援的系統版本、版次或架構 |
| 4 | 版本不存在、無法得知最新版本、下載失敗、校驗碼不符，或該版沒有這支腳本 |
| 5 | `download` 因舊複本有修改、缺少或多出檔案而停止 |

`provision.ps1` 不認得的動作是 2。設定項目不認得的動作或參數由 `param` 的 `ValidateSet` 拒絕，這時共用區段還沒有執行，結束碼由 `powershell.exe -File` 決定（預期是 1，待確認），
也不會寫結果檔。理由：固定的 `param` 讓離線檢查能逐字比對，拒絕發生在任何改動之前，不為了結束碼 2 放寬它。

不使用 3010 或 1641 表示重開機；需要重開機只以文字說明。上游軟體（7-Zip、IIS Crypto）的下載失敗或校驗碼不符是 1，且 MUST NOT 改動設定。

## 整批執行

- 每個項目在獨立的 `powershell.exe` 中依序執行；一項失敗不影響其他項目。
- 每個項目開始前印出 `執行：<項目>`。`-Only` 不讀旗標，清單只列出選到的項目。
- 旗標檔不是有效的內容（缺少、多出項目或不是布林）時以 1 停止，不執行任何項目。
- 結尾 MUST 為每個項目印出一行：`<項目>：成功`、`<項目>：略過（<原因>）` 或 `<項目>：失敗（<原因>）`。旗標關閉的項目列為 `略過（旗標關閉）`，且不執行。
- 有任何失敗時結束碼為 1。

## 選單

- 有圖形介面：產生本機網頁並以預設瀏覽器開啟，腳本立即以 0 結束，不等待網頁。網頁列出 `menu.json` 中這個系統可用的項目，
  並產生固定同一版本、帶 `-Only` 的整批指令供複製。沒有勾選時不產生指令。
- 沒有圖形介面：在 stderr 說明原因並印出整批指令，以 1 結束，不執行任何項目。

## 撰寫腳本的約定

```powershell
# provision:summary 安裝 OpenSSH 並開放 22 埠
# provision:reboot yes
param([Parameter(Position = 0)][ValidateSet('apply', 'restore')][string]$Action = 'apply', [string]$Version = '')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
# provision:common begin
# provision:common end
```

- 檔案 MUST 是 UTF-8 with BOM 與 LF。以上各行的順序固定；`common` 區段由 `uv run python -m tools embed` 寫入，不手動修改。
- `provision.ps1` 與 `menu.ps1` 的 `param` 依各自的用法，其他相同。
- 執行外部命令後 MUST 檢查結束碼，並以讀回的狀態決定是否成功。
- MUST NOT 等待輸入或視窗，MUST NOT 重開機，MUST NOT 寫入目前使用者的設定。
- 外部下載 MUST 寫明固定的 SHA-256。

共用區段提供：參數與版本的決定、系統檢查、下載與比對、原值記錄與狀態轉換、登錄值的讀取與設回、結果輸出。

## 驗證腳本

- `<名稱>.verify.ps1`，同樣的編碼與嚴格模式；MUST NOT 使用共用區段或改動系統。
- 參數 `-Expect applied` 時另外檢查 [預期狀態](../data-model.md#設定項目的預期狀態)，不符就以 1 結束。沒有參數時只輸出目前狀態。
- 每個狀態輸出一行 `state: <名稱>=<值>`，依名稱排序，至少一行；MUST NOT 含時間、PID 等必然改變的值。
