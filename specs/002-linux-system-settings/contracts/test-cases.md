# Contract: 實測案例

使用者：撰寫 002 到 005 腳本的維護者。擴充 [001 的 tools-cli](../../001-access-release-verify/contracts/tools-cli.md) 的 `test`，
命令與參數不變。沒有案例定義的腳本，流程、判定與指紋都與 001 相同。

## 檔案

- `cases/linux/<發行版>/<名稱>.json`：案例定義。
- `cases/linux/<發行版>/<名稱>.setup.sh`：前置狀態，有案例的 `setup` 為 `true` 時 MUST 存在。Bash，第一個指令是 `set -euo pipefail`。

```json
{
  "schema": 1,
  "cases": [
    {
      "name": "custom-password",
      "environments": ["container", "system-container", "vm"],
      "env": {"PROVISION_BIGRED_PASSWORD": {"random": true}},
      "logins": [
        {"name": "console", "user": "bigred", "via": "console", "password": "PROVISION_BIGRED_PASSWORD", "commands": []}
      ]
    }
  ]
}
```

## 欄位

| 欄位 | 必填 | 規則 |
|---|---|---|
| `name` | 是 | 符合 `[a-z0-9][a-z0-9-]*`，同一個檔案內不重複 |
| `environments` | 是 | 至少一個，且 MUST 是腳本宣告的環境 |
| `platforms` | 否 | 只在這些系統版本執行；省略為全部 |
| `setup` | 否 | `true` 時先執行前置腳本；預設 `false` |
| `env` | 否 | 名稱以 `PROVISION_` 開頭；值是字串或 `{"random": true}` |
| `expect` | 否 | `success`（預設）或 `failure`；後者表示兩次執行都 MUST 以非 0 結束 |
| `reboot` | 否 | `true` 時重開機後再驗證；環境 MUST NOT 包含 `container` |
| `logins` | 否 | 登入檢查，見下表 |
| `compare_image` | 否 | 在兩個容器執行的命令（字串陣列）；環境 MUST 只有 `container` |

`logins` 的每一項：

| 欄位 | 規則 |
|---|---|
| `name` | 同一個案例內不重複；決定輸出檔名 |
| `user` | 目標的使用者 |
| `via` | `console` 或 `ssh` |
| `password` | 省略時不使用密碼登入（console 為 root 代為登入，SSH 使用工具放入的一次性金鑰）；有值時是 `env` 的變數名稱，或 `{"literal": "..."}`，後者只能用於公開預設值或前置腳本內公開的測試值；只用於 `console` |
| `commands` | 登入後逐行輸入的命令；工具最後自動輸入 `exit` |

- 不認得的欄位或不合規則的值 MUST 由離線檢查的 `cases` 規則回報。
- 腳本宣告的每個環境，在每個支援的系統版本都 MUST 至少有一個案例。
- MUST NOT 寫入機密值；需要非預設密碼時使用 `{"random": true}`。隨機值每個案例產生一次，整個案例內相同，MUST NOT 印出或寫入紀錄。

## 流程

每個案例使用全新的環境。任一步失敗就停止該案例；仍會繼續執行其他案例，才能一次列出全部問題。

```text
建立環境 → 前置 → 執行 1 → 驗證 → 執行 2 → 驗證 → 重開機 → 驗證 → 全部登入 → 驗證 → 比較映像 → 清除
```

- 沒有指定的步驟不執行。每次驗證的 `state:` 行 MUST 與第一次完全相同。
- `--timeout` 是每個案例的總時限；預設值沿用 001。
- 畫面上每個案例輸出一行結果，最後輸出該環境與系統版本的一行總結；紀錄只寫總結。

## 提供給前置與驗證腳本的變數

除了 001 的 `PROVISION_TEST_ENVIRONMENT` 與 `PROVISION_TEST_PLATFORM`，有案例時另有：

| 變數 | 內容 |
|---|---|
| `PROVISION_TEST_CASE` | 案例名稱 |
| `PROVISION_TEST_STAGE` | `setup`、`run`、`reboot`、`login` 或 `image` |
| `PROVISION_TEST_SET` | 目標環境中整組腳本的目錄；前置腳本以 `sh "$PROVISION_TEST_SET/run.sh" <腳本>` 執行其他腳本 |
| `PROVISION_TEST_OUTPUT` | 輸出的目錄：`run-1.txt`、`run-2.txt`（stdout 與 stderr）、`login-<name>.txt` |
| `env` 的各變數 | 與執行時相同的值；前置腳本也會收到 |

這些目錄與檔案只有 root 可讀。驗證腳本以輸出檔確認「略過」、提醒的位置，以及密碼沒有出現；MUST NOT 自己印出密碼。

## 比較映像

`compare_image` 用於確認由同一個映像啟動的容器會產生不同的內容：

1. 執行與驗證都通過後，把容器存成暫時的映像。
2. 啟動兩個容器，各自執行指定的命令，再以 `PROVISION_TEST_STAGE=image` 執行驗證腳本。
3. 驗證腳本在這個階段 MUST 至少輸出一行 `differs: <名稱>=<值>`。兩個容器的名稱 MUST 相同，每個名稱的值 MUST 不同。這個階段不比較 `state:` 行。
4. 刪除兩個容器與暫時的映像，失敗時也一樣。

## 帶入值與中斷的處理

- 帶入的值以標準輸入寫入目標環境中權限 0600 的檔案，MUST NOT 出現在本機或目標的命令列。
- VM 層執行有案例的腳本時，連線中斷 MUST NOT 視為失敗；工具在時限內重新連線並取得結束碼與輸出。
- 重開機後，工具 MUST 確認開機識別碼已改變，並等到可以執行命令與網路就緒。
