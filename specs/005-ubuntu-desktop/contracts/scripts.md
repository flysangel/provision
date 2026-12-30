# Contract: 桌面腳本

使用者：手動執行的人、`images`、`infra` 與勾選安裝器。取用方式、結束碼與共同寫法見
[001 的契約](../../001-access-release-verify/contracts/)；拒絕參數、輸出格式與環境的處理沿用
[002 的 scripts](../../002-linux-system-settings/contracts/scripts.md)。

## 腳本與宣告

只有 Ubuntu，都宣告 `container`、`system-container` 與 `vm`。

| 腳本 | 做什麼 | 串接 | 供映像建置 | 需求 |
|---|---|---|---|---|
| `lxqt.sh` | LXQt、遠端桌面、注音、勾選安裝器 | `baseline` | 是 | FR-001 到 FR-010 |
| `xfce.sh` | XFCE、遠端桌面、注音、Firefox | `baseline` | 是 | FR-001 到 FR-005 |
| `chrome.sh` | Chrome 與受管原則 | 無 | 否 | FR-011、FR-012 |
| `vscode.sh` | VS Code、字型、擴充功能與預設設定 | 無 | 否 | FR-013 |
| `intellij-idea.sh`、`gitkraken.sh`、`lens.sh`、`postman.sh`、`gpicview.sh`、`vlc.sh` | 各自的軟體 | 無 | 否 | FR-014 |
| `libreoffice.sh` | LibreOffice 與 zh-TW 語言包、說明 | 無 | 否 | FR-015 |

桌面軟體不會安裝桌面；沒有桌面的主機也能安裝，但無法開啟。

## 帶入值

變數與規則見 [data-model.md](../data-model.md#帶入的值)。MUST NOT 以參數帶入，也 MUST NOT 把密碼寫在 `sudo` 後面：

```sh
read -rs PROVISION_RDP_PASSWORD && export PROVISION_RDP_PASSWORD
sudo --preserve-env=PROVISION_RDP_PASSWORD sh run.sh -v <版本> ubuntu/lxqt.sh
```

## 桌面腳本的順序

1. 檢查參數、全部帶入值、使用者名稱，以及不是在 cloud-init 的服務內執行。到這裡為止 MUST NOT 改動系統。
2. 執行一鍵基準，等待網路恢復。
3. 安裝套件，寫入系統設定，建立使用者，放入預設設定。
4. 啟動服務，讀回狀態。
5. 需要時在 stdout 的最後一行提醒更改密碼；中途失敗時也提醒。

## 輸出

除了 002 的 `成功：`、`略過：`、`錯誤：` 與 `提醒：`，下列內容 MUST 出現：

| 情況 | 輸出 |
|---|---|
| 固定版本的軟體被更換 | `成功：`，寫明原本的版本與新的版本 |
| 已是目標版本 | `略過：`，寫明版本 |
| 只提供最新版的軟體 | 最後寫明實際安裝的版本 |
| 使用者已有設定 | 每人每組一行 `略過：` |
| 指定重設 | 執行前的 `警告：`，寫明會刪除的內容與使用者 |
| 指定忽略憑證錯誤 | `警告：`，寫明 Chrome 不再檢查網站憑證，以及如何恢復 |
| 校驗碼或指紋不符 | `錯誤：`，寫明預期與實際的值 |
| 主機已有另一種桌面 | 說明遠端登入改用這次安裝的桌面 |

## 使用上的限制

- 執行後才建立的使用者沒有預設設定；要再執行一次腳本。
- VS Code 的擴充功能只在第一次放入設定時安裝；`exiasr.hadolint` 需要另外安裝 003 的 hadolint。
- Chrome 的憑證旗標只影響從選單開啟的 Chrome；沒有帶入變數重跑就恢復檢查。
- 主機已由其他方式加入相同的套件庫時，腳本會停止並寫明檔案，由使用者決定是否移除。

## 映像建置

- 沒有服務管理程式時，腳本結束後（包含失敗）MUST NOT 留下這次產生的 TLS 或 RSA 私鑰。
- 使用遠端桌面的映像 MUST 在容器第一次啟動時、xrdp 啟動之前，以 root 執行：

  ```sh
  /usr/local/sbin/provision-desktop-keys
  ```

  它不需網路也沒有參數，不覆寫既有金鑰。成功為 0，失敗為 1。SSH 的金鑰另見 002 的 `provision-ssh-keys`。
- 啟動 D-Bus、`xrdp-sesman` 與 `xrdp` 由映像負責。

## `infra` 首次開機

與 002 的 `baseline.sh` 相同，MUST NOT 直接在 `runcmd` 內執行，要以 `systemd-run --no-block` 另開服務，密碼以權限 0600 的檔案傳入。
用法見 [002 的契約](../../002-linux-system-settings/contracts/scripts.md#infra-首次開機)，把腳本換成 `ubuntu/lxqt.sh` 或 `ubuntu/xfce.sh`。

## 勾選安裝器

- 選單名稱是「Provision 安裝器」，命令是 `provision-installer`，沒有參數，以一般使用者執行。
- 視窗標題 MUST 含 `provision <版本>（指定）` 或 `provision <版本>（自動選）`。
- 結束碼：0 為全部成功或略過，或使用者取消；1 為有任何失敗、沒有 sudo 權限或無法取得清單。
- 只供測試的環境變數與 001 的入口相同：`PROVISION_RELEASE_URL`、`PROVISION_RAW_URL`。

## 共用函式檔

見 [research.md](../research.md) R2。載入方式與離線檢查的規則沿用 002：函式檔不得載入其他函式檔，腳本自己載入需要的每一個，且 `lib/system.sh` 在前。
