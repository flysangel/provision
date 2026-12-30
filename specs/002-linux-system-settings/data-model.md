# Data Model: Linux 系統設定

沒有資料庫；全部是目標機器上的檔案與 repo 內的檔案。決定的理由見 [research.md](./research.md)。
001 的定義（腳本、紀錄、發佈版本）見 [../001-access-release-verify/data-model.md](../001-access-release-verify/data-model.md)，這裡只寫擴充的部分。

## 執行環境

| 識別字 | 條件（依序判斷） | 對應的實測環境 |
|---|---|---|
| `none` | 沒有服務管理程式在執行 | `container` |
| `system-container` | 有服務管理程式，且在容器內 | `system-container` |
| `vm` | 有服務管理程式，且有 hypervisor | `vm` |
| `physical` | 其他 | 沒有；無法實測 |

各步驟在各環境的處理（「略過」都 MUST 印出原因）：

| 步驟 | `none` | `system-container` | `vm` | `physical` |
|---|---|---|---|---|
| 安裝軟體、寫入設定檔 | 做 | 做 | 做 | 做 |
| 啟動服務、設為開機啟動 | 略過 | 做 | 做 | 做 |
| 立即套用核心參數 | 略過 | 做 | 做 | 做 |
| 產生 SSH 金鑰 | 略過 | 做 | 做 | 做 |
| Alpine 的 DNS | 略過 | 做 | 做 | 做 |
| 移除 cloud-init | 略過 | 做 | 做 | 做 |
| swap | 略過 | 略過 | 做 | 做 |
| netplan | 略過 | 略過 | 做 | 做 |
| guest agent、MKS 儀表板 | 略過 | 略過 | 做 | 略過 |

## 帶入的值

| 環境變數 | 預設值 | 規則 |
|---|---|---|
| `PROVISION_BIGRED_PASSWORD` | `bigred`（公開預設值，只在建立帳號時使用） | 不得為空或含換行；只由 `bigred` 讀取，讀取後就從環境移除 |
| `PROVISION_TIMEZONE` | `Asia/Taipei` | MUST 是 `/usr/share/zoneinfo` 內的檔案，不得含 `..` 或以 `/` 開頭 |
| `PROVISION_NTP_SERVER` | `tock.stdtime.gov.tw` | 一個主機名稱或 IP |
| `PROVISION_APT_MIRROR` | `http://tw.archive.ubuntu.com/ubuntu/` | `http://` 或 `https://` 開頭，不含空白；只用於 Ubuntu |
| `PROVISION_DNS` | `168.95.1.1 8.8.8.8` | 以空白分隔的 IP，或 `dhcp`；只用於 Alpine |
| `PROVISION_WAIT_TIMEOUT` | `600` | 正整數秒數；等待 cloud-init 與套件管理的總時限 |

密碼以外的變數為空字串時視為沒有指定。值不合規則時，MUST 在改動系統前停止。
`PROVISION_PASSWORD_REMINDER=defer` 是串接時的內部變數，不供使用者設定。

## `bigred` 帳號

| 目前狀態 | 沒有帶入密碼 | 帶入密碼 |
|---|---|---|
| 不存在，UID 1001 未被占用 | 建立並設為公開預設值 | 建立並設為帶入的值 |
| 不存在，UID 1001 已被占用 | 失敗，不更動任何使用者 | 失敗，不更動任何使用者 |
| 已存在 | 密碼不變 | 與目前不同才更新 |

- 已存在但 UID 不是 1001：保留並說明。兩種情況都 MUST 確保屬於管理群組（Alpine 為 `wheel`，Ubuntu 為 `sudo`），且該群組可使用 sudo。
- 是否提醒只看目前的雜湊：

```text
等於公開預設值 ─ 改密碼 ─→ 不等於（不提醒）
      ↑                        │
      └──── 又改回預設值 ──────┘
```

## 目標機器上的檔案

| 檔案 | 由誰寫入 | 用途 |
|---|---|---|
| `/etc/profile.d/provision-motd.sh` | `base` | 登入訊息 |
| `/mks/bin/dashboard.sh` | `base` | MKS 儀表板 |
| `/mks/dialog/*.info` | 使用者 | 儀表板的自訂內容；腳本 MUST NOT 更動 |
| `/etc/systemd/system/mks.service`、`/etc/inittab` 的 tty1 | `base` | 在 tty1 啟動儀表板（Ubuntu、Alpine） |
| `/etc/resolv.conf`、`/etc/dhcpcd.conf`、`/etc/udhcpc/udhcpc.conf` | `base`（Alpine） | 固定 DNS，或還原成採用 DHCP |
| `/usr/local/sbin/provision-password-check` | `bigred` | 判斷目前是否為公開預設密碼 |
| `/etc/profile.d/provision-password.sh` | `bigred` | 登入時的提醒 |
| `/etc/sudoers.d/10-provision-admin` | `bigred` | 管理群組可使用 sudo |
| `/etc/sudoers.d/20-provision-nopasswd` | `sudo` | 管理群組免密碼 |
| `/etc/sudoers.d/90-provision-password-check` | `bigred` | 只允許 `bigred` 免密碼執行密碼判斷 |
| `/swapfile`、`/etc/fstab` | `swap-on`、`swap-off` | swap |
| `/etc/sysctl.d/zz-provision-network.conf` | `network` | 核心網路參數 |
| `/etc/systemd/network/*.network.d/provision-no-ipv6.conf` | `network`（Ubuntu） | 避免 networkd 重新打開 IPv6 |
| `/etc/localtime`、`/etc/chrony/chrony.conf` | `time` | 時區與校時 |
| `/etc/rc.local`、`/etc/systemd/system/rc-local.service` | `boot-scripts`（Ubuntu） | 開機腳本；Alpine 使用 `/etc/local.d/*.start` |
| `/etc/ssh/sshd_config.d/00-provision.conf`、`/etc/ssh/ssh_config.d/00-provision.conf` | `ssh` | SSH 設定 |
| `/usr/local/sbin/provision-ssh-keys` | `ssh` | 產生主機與使用者金鑰 |
| `/etc/apk/repositories` | `apk` | Alpine 套件來源 |
| `/etc/apt/sources.list` 或 `ubuntu.sources`、`/etc/apt/apt.conf.d/20auto-upgrades` | `apt` | Ubuntu 套件來源與停用自動更新 |
| `/etc/default/locale`、`/etc/default/keyboard`、`/etc/profile.d/provision-locale.sh` | `locale` | 語系與鍵盤 |
| `/etc/netplan/90-provision.yaml` | `netplan` | DHCP 以網卡位址識別，附靜態 IP 範本 |

`/etc/profile.d/` 的內容 MUST 是 Bash 與 BusyBox ash 都能執行的寫法，因為 Alpine 的其他使用者可能以 ash 登入。

## 常用工具

驗證時逐項確認命令存在。

| 命令 | Alpine 套件 | Ubuntu 套件 |
|---|---|---|
| `sudo`、`bash` | `sudo`、`bash` | 同名 |
| bash 補全 | `bash-completion` | `bash-completion` |
| `ssh`、`ssh-keygen` | `openssh-client`、`openssh-keygen` | `openssh-client` |
| `sshpass`、`jq`、`nano`、`tree`、`wget`、`curl`、`dialog`、`git`、`shellcheck`、`tini` | 同名 | 同名 |
| `getfacl` | `acl` | `acl` |
| `7z` | `7zip` | 22.04 為 `p7zip-full`，其他為 `7zip` |
| `envsubst` | `gettext` | `gettext-base` |
| `inotifywait` | `inotify-tools` | `inotify-tools` |
| `nc` | `netcat-openbsd` | `netcat-openbsd` |
| `dig` | `bind-tools` | `bind9-dnsutils` |
| `ip` | `iproute2` | `iproute2` |
| `ping` | `iputils` | `iputils-ping` |
| `traceroute` | BusyBox 內建 | `traceroute` |
| `ps` | `procps-ng` | `procps` |
| 只有 Alpine：`yq` 與 GNU 版的 `grep`、`find`、`ls`、`lsblk`、`strings`、`mkfs.ext4` | `yq-go`、`grep`、`findutils`、`coreutils`、`util-linux`、`binutils`、`e2fsprogs` | 不適用 |
| 只有 Ubuntu：`ifconfig`、`iftop` | 不適用 | `net-tools`、`iftop` |

## MKS 儀表板

標題為 `Micro Kube System`，欄位名稱使用英文，因為本機 console 沒有中文字型。

| 區塊 | 欄位 |
|---|---|
| System | 主機名稱、時間、開機多久、CPU 型號與核心數、CPU 使用率、記憶體總量與用量、根磁碟總量與用量 |
| Network | 預設路由的介面、IPv4、MAC、閘道與是否可達、第一個 DNS 與是否可達 |
| 自訂 | `/mks/dialog/*.info` 的內容，依檔名順序 |

每 20 秒更新。取不到的欄位留空，MUST NOT 讓程式結束；程式意外結束時由服務管理程式重新啟動。

## 腳本：載入的函式檔（擴充 001）

| 欄位 | 來源 | 規則 |
|---|---|---|
| 載入的函式檔 | 腳本中 `. "$PROVISION_RUN_DIR/lib/<名稱>.sh"` 的字面值 | MUST 存在，且先以 `run.sh --fetch` 取得；函式檔不得再載入別的函式檔 |

## 內容指紋（擴充 001）

輸入是 001 定義的檔案，再加上：

1. 腳本與直接、間接串接的腳本所載入的 `lib/<名稱>.sh`。
2. 這支腳本自己的 `cases/linux/<發行版>/<名稱>.json` 與 `<名稱>.setup.sh`；存在時才納入。

兩項都沒有時，輸入與 001 完全相同，所以指紋不變。

## 實測案例

位置：`cases/linux/<發行版>/<名稱>.json`。欄位與流程見 [contracts/test-cases.md](./contracts/test-cases.md)。不進入發佈檔案。

一筆紀錄的結果由該環境的全部案例決定：任一案例失敗就是 `fail`，全部通過才是 `pass`。

## 實測紀錄（與 001 相容）

`schema` 維持 1，欄位不變。`reason` 增加下列固定文字：

| 原因 | 時機 |
|---|---|
| `前置狀態失敗` | 前置腳本以非 0 結束 |
| `預期失敗卻成功` | `expect` 為 `failure` 的案例以 0 結束 |
| `重開機失敗` | 時限內沒有完成重開機，但總時限未到 |
| `重開機後驗證失敗` | 重開機後的驗證以非 0 結束 |
| `登入檢查失敗` | 無法登入，或登入後的驗證以非 0 結束 |
| `映像比較失敗` | 兩個容器的步驟失敗、沒有 `differs:` 行，或值相同 |

其他失敗沿用 001 的原因文字。
