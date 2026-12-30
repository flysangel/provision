# Contract: 系統設定腳本

使用者：手動執行的人、`infra`、`images`，以及 003 到 005 的腳本。取用方式與結束碼見
[001 的 access-cli](../../001-access-release-verify/contracts/access-cli.md)；腳本的共同寫法見
[001 的 script-contract](../../001-access-release-verify/contracts/script-contract.md)。

## 腳本與宣告

C 為 `container`、S 為 `system-container`、V 為 `vm`。

| 腳本 | 發行版 | 做什麼 | 環境 | 供映像建置 | 需求 |
|---|---|---|---|---|---|
| `baseline.sh` | 兩者 | 一鍵基準設定 | C S V | 否 | FR-001 到 FR-003 |
| `base.sh` | 兩者 | 登入訊息、常用工具、guest agent、MKS 儀表板；Alpine 另含 DNS | C S V | 是 | FR-005、FR-024 |
| `bigred.sh` | 兩者 | 建立使用者、設定密碼與提醒 | C S V | 是 | FR-006 到 FR-008 |
| `swap-off.sh` | 兩者 | 停用 swap | V | 否 | FR-009 |
| `swap-on.sh` | 兩者 | 啟用 swap | V | 否 | FR-010 |
| `network.sh` | 兩者 | IPv4 轉送、關閉 ICMP redirect、停用 IPv6 | C S V | 否 | FR-011 |
| `time.sh` | 兩者 | 時區與校時 | C S V | 是 | FR-012 |
| `boot-scripts.sh` | Alpine | 啟用開機腳本服務 | S V | 否 | FR-013 |
| `boot-scripts.sh` | Ubuntu | 啟用開機腳本服務 | C S V | 否 | FR-013 |
| `ssh.sh` | 兩者 | SSH 設定與金鑰 | C S V | 是 | FR-014 到 FR-016 |
| `sudo.sh` | 兩者 | 鎖定 root 密碼、免密碼 sudo | C S V | 是 | FR-017 |
| `apk.sh` | Alpine | 套件來源；由 `base.sh` 串接 | C S V | 否 | FR-022 |
| `apt.sh` | Ubuntu | 套件來源、停用自動更新 | C S V | 否 | FR-018、FR-022 |
| `cloud-init-remove.sh` | Ubuntu | 移除 cloud-init | S V | 否 | FR-019 |
| `locale.sh` | Ubuntu | 語系與鍵盤 | C S V | 是 | FR-020 |
| `netplan.sh` | Ubuntu | DHCP 以網卡位址識別、靜態 IP 範本 | V | 否 | FR-021 |

沒有宣告的環境代表全部步驟都會略過（FR-026）。在那裡被 `baseline.sh` 串接時，腳本 MUST 印出「略過」並以 0 結束。

## 一鍵基準的順序

- Alpine：`base`（內含 `apk`）、`bigred`、`swap-off`、`network`、`time`、`boot-scripts`、`ssh`、`sudo`。
- Ubuntu：`cloud-init-remove`、`apt`、`base`、`bigred`、`swap-off`、`network`、`time`、`boot-scripts`、`locale`、`ssh`、`sudo`、`netplan`。

`cloud-init-remove` 排第一，因為 cloud-init 進行中可能改寫後面的設定，而且等待逾時的時候還沒有改動其他東西。
`ssh` 在 `bigred` 之後，才會為它產生金鑰；`sudo` 在 `bigred` 之後，才有可使用 sudo 的帳號。

## 帶入值

變數、預設值與規則見 [data-model.md](../data-model.md#帶入的值)。MUST NOT 以參數帶入：有任何參數時，腳本以 1 結束，且不印出參數內容。

以一般使用者執行時，密碼 MUST NOT 寫在 `sudo` 後面，因為 `sudo 變數=值` 會出現在行程清單：

```sh
read -rs PROVISION_BIGRED_PASSWORD && export PROVISION_BIGRED_PASSWORD
sudo --preserve-env=PROVISION_BIGRED_PASSWORD sh run.sh -v <版本> ubuntu/baseline.sh
```

## 輸出

- 每支腳本以 `成功：` 或 `略過：` 說明結果，錯誤寫到 stderr（001 的函式）。略過的步驟 MUST 各印一行，並寫明原因。
- 帶入的密碼 MUST NOT 出現在任何輸出。
- 目前的密碼等於公開預設值時，stdout 的最後一行是提醒，以 `提醒：` 開頭，寫明帳號與更改密碼的指令。
  由 `baseline.sh` 串接時只在最後印一次；中途失敗時也會印。
- 互動登入 `bigred` 時的提醒含固定的英文標記 `WARNING: default password`，並附中文說明。

## 映像建置

- 沒有服務管理程式時，任何腳本結束後（包含失敗）MUST NOT 留下這次產生的主機金鑰或使用者金鑰。
- 使用 SSH 的映像 MUST 在容器第一次啟動時、sshd 啟動之前，以 root 執行：

  ```sh
  /usr/local/sbin/provision-ssh-keys
  ```

  它不需網路也沒有參數，產生缺少的主機金鑰與 `/home` 使用者的金鑰，不覆寫既有金鑰。成功為 0，任一項失敗為 1。

## `infra` 首次開機

Ubuntu 的 `baseline.sh` 與 `cloud-init-remove.sh` 會等 cloud-init 結束，所以 MUST NOT 直接在 `runcmd` 內執行；直接執行時會立即失敗並說明。
Alpine 的 `baseline.sh` 不處理 cloud-init，也不等它結束，所以可直接在 `runcmd` 內執行。
改為另開服務，密碼以只有 root 可讀的檔案傳入：

```yaml
runcmd:
  - [systemd-run, --no-block, --unit=provision-baseline,
     --property=EnvironmentFile=/root/provision.env, sh, /root/run.sh, -v, "<版本>", ubuntu/baseline.sh]
```

- `/root/provision.env` 內容是 `PROVISION_BIGRED_PASSWORD=<值>`，由 `infra` 自己產生與刪除，權限 MUST 為 0600。
- 結果以 `systemctl status provision-baseline` 或 `journalctl -u provision-baseline` 查看。
- 下游的修改在各自的 repo 進行；舊名稱的對照見 [research.md](../research.md) R3。

## 共用函式檔

供 002 到 005 的腳本使用，載入方式見 [research.md](../research.md) R2。

| 檔案 | 提供 |
|---|---|
| `lib/system.sh` | 判斷執行環境、拒絕參數、安裝缺少的套件、內容有變才寫檔、啟用並啟動服務、清除這次產生的金鑰 |
| `lib/base.sh` | 登入訊息、儀表板程式與它們的服務設定 |
| `lib/account.sh` | 比對公開預設密碼、印出提醒、安裝登入時的提醒 |
| `lib/ssh.sh` | 伺服器與用戶端設定、`provision-ssh-keys` 的內容 |

離線檢查增加兩條規則：

| 代號 | 規則 |
|---|---|
| `library` | 載入的函式檔路徑是字面值且存在、已先取得；`lib/` 內的檔案不載入其他函式檔 |
| `cases` | 案例定義符合 [test-cases.md](./test-cases.md)，且有對應的腳本 |

`syntax`、`lint`、`format` 也檢查 `cases/` 內的前置腳本。
