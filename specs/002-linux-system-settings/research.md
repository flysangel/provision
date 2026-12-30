# Research: Linux 系統設定

**Date**: 2026-12-30 | **Spec**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md)

標「實測」的內容是 2026-12-30 在維護者的機器上，以 001 釘住的映像啟動用完即丟的 VM、系統容器或容器得到的結果。
標「舊腳本」的內容來自舊 `provision` repo 的 `system/` 腳本。標「待確認」的內容沒有依據，實作時 MUST 先確認。

## plan-input 逐項對照

執行 plan 前已逐項與 constitution v1.1.0、spec 及其他 [constraint] 項目比對，沒有發現衝突。

| # | 項目 | 比對結果 | 如何遵守或考量 |
|---|---|---|---|
| 1 | [constraint] 密碼以環境變數帶入，不接受命令列參數，避免出現在行程清單 | 與原則 III、FR-007 一致 | 只讀 `PROVISION_BIGRED_PASSWORD`；全部設定腳本都拒絕任何參數，且不印出內容（R4、R7）。實測工具也不把帶入的值放在命令列（R19） |
| 2 | [constraint] 儀表板程式、服務設定與登入訊息等附帶內容內嵌在 .sh 腳本，不改變 001 發佈檔案的範圍 | 與原則 X、001 的 data-model 一致 | 附帶內容都是 `linux/` 下 `.sh` 內的 here-document。發佈檔案的種類仍是 `run.sh`、`lib/`、各發行版的腳本與索引；新增的共用函式檔屬於既有的 `lib/`（R2）。案例定義放在 `cases/`，不發佈（R18） |
| 3 | [constraint] 擴充實測時，001 示範腳本的判定結果與既有紀錄格式維持相容 | 與 FR-027 一致 | 不修改 `run.sh` 與 `lib/common.sh`；沒有案例也沒有使用其他共用函式檔的腳本，指紋算法的輸入不變；紀錄的 `schema` 與欄位不變，只增加固定的原因文字（R2、R18） |
| 4 | [constraint] 維護工具只用 Python 標準函式庫 | 與原則 X 一致 | 案例用 JSON；登入檢查的終端機用標準函式庫的 `pty`；`pyproject.toml` 仍沒有依賴（R18、R19） |
| 5 | [not-a-constraint] images 目前逐支取用：Ubuntu 的 base、bigred、ntp、locale、sshenv、sudopw；Alpine 的 base、bigred、ntp、sshenv、sudopw | 與 US4-15 一致 | 採納取用範圍：對應的腳本都宣告 `container` 與 `image-build yes`。不沿用三個舊名稱，理由與對照見 R3 |
| 6 | [not-a-constraint] 套用 netplan 可能中斷 VM 實測的 SSH 連線；移除 cloud-init 後，實測用的帳號與網路設定必須仍可使用 | 與 US4-11、US4-13 一致 | 採納：VM 層改為在背景執行並重新連線取結果（R19）；移除 cloud-init 時保留網路設定、sudoers 與 SSH 設定（R14）。實測移除並重開機後，三個 Ubuntu 版本都能以原帳號登入 |

## R1. 判斷執行環境

- **Decision**: 依序判斷，第一個成立的就是結果：
  1. 沒有 `/run/systemd/system`，也沒有 `/run/openrc/softlevel`：沒有服務管理程式。
  2. `/proc/1/environ` 有 `container=`，或存在 `/run/.containerenv`、`/.dockerenv`：系統容器。
  3. `/proc/cpuinfo` 有 `hypervisor` 旗標：VM。
  4. 其他：實體機。
- **Rationale**: 不需安裝任何工具，兩個發行版相同。實測：四個 VM 都有 `hypervisor` 旗標；四個 Incus 容器的 PID 1 都有 `container=lxc`，
  但也看得到主機的 `hypervisor` 旗標，所以順序不能對調。
- **Alternatives considered**: `systemd-detect-virt`（Alpine 沒有）；以有沒有 `systemctl` 判斷（建置映像時也可能有）。

## R2. 共用函式的位置

- **Decision**: 新增 `linux/lib/` 下的 `system.sh`（環境判斷、套件安裝、寫檔）、`base.sh`（登入訊息與儀表板）、`account.sh`（預設密碼的判斷與提醒）、
  `ssh.sh`（SSH 設定與金鑰產生程式）。腳本以下列兩行載入，路徑 MUST 是字面值：

  ```bash
  sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
  . "$PROVISION_RUN_DIR/lib/system.sh"
  ```

  內容指紋納入腳本與它串接的腳本所載入的函式檔。
- **Rationale**:
  - `run.sh` 與 `lib/common.sh` 都不改，001 的 24 筆紀錄維持有效；之後改這些函式檔，也只影響載入它的腳本。
  - `--fetch` 是 001 既有的內部命令，單支取用、整組與實測都會取檔並校驗。只取單支時，入口只會自動取 `lib/common.sh`，所以要明確取得。
  - 只有納入指紋，函式改變後才會要求重測（原則 VI）。
  - 實測：這個寫法通過 ShellCheck 0.11.0 與 shfmt 3.8.0 的現有規則。
- **Alternatives considered**: 加進 `lib/common.sh`（每次修改都要重測全部腳本，001 的紀錄也會失效）；每支腳本各寫一份（四種環境的判斷會不一致）。

## R3. 腳本的切分與名稱

- **Decision**: 名稱與宣告見 [contracts/scripts.md](./contracts/scripts.md)。與舊名稱的對照：`ntp` 為 `time`、`sshenv` 為 `ssh`、`sudopw` 為 `sudo`、
  `ipv46` 為 `network`、`rclocal` 為 `boot-scripts`、`disableSwap` 為 `swap-off`、`enableSwap` 為 `swap-on`、`disableCloudinit` 為 `cloud-init-remove`、
  `aconfig` 為 `baseline`；`base`、`bigred`、`locale`、`apt`、`netplan` 不變。
- **Rationale**: 001 的檔名規則只允許小寫英數字與連字號，`disableSwap` 這類名稱本來就不能沿用；取用網址也已改變，下游一定要改指令，
  所以一次換成說明用途的名稱。Alpine 的套件來源獨立成 `apk`，US4-8 才能單獨驗證，並由 `base` 串接。
- **Alternatives considered**: 部分沿用舊名（新舊混用）；把 Alpine 套件來源留在 `base` 內（無法單獨執行）。

## R4. 帶入值的方式

- **Decision**: 全部以 `PROVISION_` 開頭的環境變數帶入；有任何參數就停止，訊息不印出參數。變數存在但為空字串時，密碼視為錯誤，其他變數視為沒有指定。
- **Rationale**: 環境變數由入口與 `provision_run` 自然傳給串接的腳本。密碼是空字串多半是下游的範本沒有填到值，靜靜改用公開預設值會造成弱密碼。
- **注意**: `sudo 變數=值 命令` 會讓值出現在 sudo 的參數。文件 MUST 示範先 `export` 再用 `sudo --preserve-env=<變數>`，或在 root shell 執行。
- **Alternatives considered**: 從標準輸入或檔案讀取密碼（違反 constraint 1 指定的方式）。

## R5. 套件安裝

- **Decision**: 只安裝缺少的套件。apt 使用 `DPkg::Lock::Timeout`、非互動模式與保留既有設定檔的選項；更新清單失敗時在時限內重試。
  沒有服務管理程式時，安裝前記下既有的 SSH 主機金鑰，結束時（包含失敗）刪除這次多出的。
- **Rationale**: 重跑時不需網路也不會改變狀態。首次開機時常有其他程式占用套件鎖。實測：Ubuntu 容器安裝 `openssh-server` 會自動產生三把主機金鑰，
  違反 FR-016，所以必須清除；Alpine 不會。
- **Alternatives considered**: 舊腳本以 `/run` 標記檔跳過整支腳本（只代表跑過，不代表狀態正確，違反原則 VIII）。

- **實作時的決定**: 執行 `apt-get` 時移除 `TERM`。實測：26.04 在有 `TERM` 但沒有終端機時，套件的安裝腳本呼叫 `adduser`
  會因 Perl 的 taint 檢查失敗，使整個安裝失敗。

## R6. 常用工具（spec 留給 plan）

- **Decision**: 清單見 [data-model.md](./data-model.md#常用工具)，驗證時逐項確認命令存在。
- **Rationale**: 以舊腳本的清單為基礎，兩邊盡量相同。實測套件庫後的調整：
  - Ubuntu 26.04 沒有 `p7zip-full`，24.04 起改用 `7zip`；22.04 的 `7zip` 只有 `7zz`，沒有 `7z` 命令（實測），沿用 `p7zip-full`。
  - `yq` 只放在 Alpine：Ubuntu 22.04 套件庫沒有。
  - 不放 `rsyslog`、`software-properties-common`：不是操作主機的工具，需要的腳本自己安裝。
  - 只裝 SSH 用戶端；伺服器由 `ssh.sh` 安裝，避免單獨執行 `base` 就多開一個服務。
- **Alternatives considered**: 完全照抄舊清單（在 26.04 會失敗）。

## R7. 預設密碼的判斷與提醒

- **Decision**: 公開預設密碼沿用舊腳本的 `bigred`。
  - 以 `/etc/shadow` 的雜湊重新計算來比對：Ubuntu 用 `perl-base` 的 `crypt`，Alpine 用 BusyBox `mkpasswd`；密碼只經由標準輸入傳遞。
  - `bigred.sh` 安裝 root 擁有的 `/usr/local/sbin/provision-password-check`，並以 sudoers 只允許 `bigred` 免密碼執行這一支。
    `/etc/profile.d/` 的提醒在互動登入時呼叫它；結果無法判斷時也提醒。
  - 帶入的密碼與目前相同時不重設，雜湊才不會每次都變。
  - `baseline` 以 `PROVISION_PASSWORD_REMINDER=defer` 讓 `bigred.sh` 不印提醒，改在自己結束時印在最後一行，失敗時也一樣。
  - 登入提醒同時寫英文與中文，因為本機 console 沒有中文字型。
- **Rationale**: 每次都看目前的雜湊，所以改掉就停止，改回預設值又會提醒，也不必管是誰帶入的（FR-007）。
  實測：Ubuntu 三個版本（yescrypt）與 Alpine（SHA-512）都能比對成功；sudoers 規則在四個 VM 上通過語法檢查，
  22.04、24.04 與 Alpine 的 console 登入時能執行。26.04 的 `sudo` 是 sudo-rs；實作時實測，系統容器與 VM 的 console、SSH 登入都能執行。
- **實作時的決定**: sudoers 規則以 `""` 限制不帶參數；`--stdin`（與指定的密碼比對）只有 root 能用，`bigred` 才不能用它猜密碼。
  Alpine 的 `mkpasswd` 不支援的雜湊（例如 yescrypt）視為無法判斷，所以會提醒。
- **Alternatives considered**: 建立時留下標記檔（使用者改密碼後不會消失）；`chage` 強制到期（會擋住登入，不是提醒）；
  `pam_exec`（Alpine 預設的 SSH 與 console 不一定使用 PAM）。

## R8. MKS 儀表板與登入訊息（spec 留給 plan）

- **Decision**: 一支 Bash 程式 `/mks/bin/dashboard.sh`，每 20 秒重畫 tty1，內容見 [data-model.md](./data-model.md#mks-儀表板)。
  擴充方式是在 `/mks/dialog/` 放 `*.info` 文字檔，依檔名順序顯示，超過一個畫面時輪流換頁；重跑 `base` MUST NOT 刪除它們。
  - Ubuntu：`mks.service` 占用 tty1，並停用 `getty@tty1`。
  - Alpine：`/etc/inittab` 的 `tty1` 改為執行儀表板並保留 tty2 登入；映像有 `cloud-getty` 服務時移出開機流程。
  - 登入訊息是 `/etc/profile.d/provision-motd.sh`，只在互動登入時顯示；Ubuntu 停用 `/etc/update-motd.d/`，Alpine 清空 `/etc/motd`。
- **Rationale**: 只有文字，不需要舊腳本的 `dialog`、背景程式與暫存檔。實測：Ubuntu 三個版本以 systemd 服務、Alpine 以 inittab，重開機後 tty1 都顯示測試內容，
  且能從 `/dev/vcs1` 讀回畫面來驗證。實測也發現 Alpine 雲端映像的 `cloud-getty` 每次開機都改寫 inittab，不停用就會蓋掉儀表板。
- **實作時的決定**:
  - 固定 DNS 時，dhcpcd 以 `nohook resolv.conf`、udhcpc 以 `RESOLV_CONF="no"` 停止改寫 `/etc/resolv.conf`，並讓執行中的用戶端重新讀取設定。
    實測：Alpine 3.25 的 VM 與系統容器都使用 dhcpcd，且要指定介面名稱才會通知執行中的程序。
  - 預設閘道以 `ping`、DNS 以 `dig` 查詢根網域判斷是否可達，每 20 秒各一次。
- **不沿用** `/mks/script/*.sh`：它以 root 定期執行目錄內的腳本，且只有 Ubuntu 有；動態內容可由使用者自己的排程寫入 `.info`。
- **Alternatives considered**: 沿用 `dialog` 介面（畫面會停在等待按鍵，且需要兩支程式）。

## R9. guest agent

- **Decision**: 只安裝 `qemu-guest-agent` 並設為開機啟動。沒有 `/dev/virtio-ports/org.qemu.guest_agent.0` 時仍安裝，啟動標明「略過」。
  VM 實測加上對應的 virtio-serial 通道。
- **Rationale**: 實測環境只有 QEMU；其他虛擬化平台無法驗證，依原則 VII 不加入相容處理。實測：Ubuntu 三個版本與 Alpine 加上通道後，
  重開機前後服務都執行中。Ubuntu 的服務由裝置出現時啟動，所以 `is-enabled` 是 `static`。
- **Alternatives considered**: 同時安裝 `open-vm-tools`（舊腳本的做法，沒有 VMware 可驗證）。

## R10. swap

- **Decision**:
  - 停用：對 `/proc/swaps` 的每一項執行 `swapoff`，註解 `/etc/fstab` 中類型為 `swap` 的行，Ubuntu 另外遮罩 `swap.target`。
    只刪除「原本啟用中，或 fstab 列為 swap」且帶有 swap 簽章的一般檔案。
  - 啟用：建立 `/swapfile`。大小為 `/proc/meminfo` 的 MemTotal 四捨五入到 GiB 再加 2；先檢查可用空間，寫在暫存檔名並在失敗時刪除，完成才改名。
    同名檔案存在但不是 swap 時停止，不覆寫。啟用時解除遮罩，Alpine 另外確認 `swap` 服務在開機流程中。
- **Rationale**: 舊腳本的 `rm -rf /swap*` 會刪掉只是名稱像 swap 的檔案；`free -g` 無條件捨去，2 GB 的 VM 會算成 1（實測 MemTotal 約 1.93 GiB）。
  遮罩 `swap.target` 是為了擋下不經 fstab 自動啟用的 swap 分割區。
- **實測**: 三個 Ubuntu 版本遮罩 `swap.target` 並重開機後，設為開機啟動的 swap 單元沒有啟用；
  三個 Ubuntu 版本與 Alpine 重開機後，`/swapfile` 都由 fstab 啟用。
- **實作時的決定**: 停用時先刪除檔案才註解 fstab，中斷後重跑仍能從 fstab 找到檔案。`/swapfile` 有 swap 簽章但沒有啟用時，
  視為先前留下的 swap 檔而換成新的。
- **Alternatives considered**: 只改 fstab（擋不住自動偵測的分割區）。

## R11. 網路參數

- **Decision**: 寫入 `/etc/sysctl.d/zz-provision-network.conf`：IPv4 轉送為 1；`all`、`default` 與各介面的 `accept_redirects`、`send_redirects` 為 0；
  IPv6 的 `all`、`default`、`lo` 為停用。Ubuntu 以重新啟動 `systemd-sysctl` 套用；Alpine 安裝 `procps-ng` 後以 `sysctl -p` 套用。
  Ubuntu 另外為 `/run/systemd/network/` 的每個 `.network` 在 `/etc/systemd/network/<檔名>.d/` 加入設定：
  `LinkLocalAddressing=no`、`IPv6AcceptRA=no`、`DHCP=ipv4`（最後一項只用於原本使用 DHCP 的介面）。
- **Rationale**:
  - 實測發現舊腳本的缺陷：只寫 sysctl 時，三個 Ubuntu 版本重開機後網卡的 `disable_ipv6` 都變回 0，並取得 IPv6 位址，因為 systemd-networkd 會重新打開。
    加上設定後，三個版本重開機都維持 1 且沒有 IPv6 位址。Alpine 只靠 sysctl 就有效。
  - `send_redirects` 只要 `all` 或介面其中之一為 1 就會送出，所以要設定每個介面。實測：22.04 的 `sysctl -p` 不支援萬用字元，`systemd-sysctl` 支援。
- **已知限制**: 之後新增的 netplan 介面要重跑 `network` 才會停用 IPv6。
- **Alternatives considered**: 核心參數 `ipv6.disable=1`（要改開機設定，且監聽 `::` 的程式會失敗）；修改 netplan（FR-002 要求它最後才套用）。

## R12. 時區與校時

- **Decision**: 兩個發行版都用 chrony，並以完整的 `/etc/chrony/chrony.conf` 只使用指定的校時伺服器。時區 MUST 存在於 `/usr/share/zoneinfo`。
  系統容器內加上 `-x`（不控制時鐘），Ubuntu 另以 systemd drop-in 取消「容器內不啟動」的條件。
  驗證確認服務執行中、開機啟動，且 `chronyc` 列出的來源只有指定的伺服器；不要求已同步。
- **Rationale**: 實測：Ubuntu 26.04 與 Alpine 雲端映像預設就是 chrony；22.04、24.04 預設是 `systemd-timesyncd`，安裝 chrony 會取代它。
  套件附的設定含其他伺服器，所以整份取代。FR-025 要求系統容器照做服務；實測加上 `-x` 與 drop-in 後，四個版本的服務都執行中，
  而 26.04 的服務檔原本寫明容器內不啟動。容器的時鐘由主機決定，`-x` 符合實情。
- **Alternatives considered**: 沿用各版本的預設服務（三種設定格式）；`ntpdate` 校時一次（不是持續校時）。

## R13. 開機腳本服務

- **Decision**: Alpine 啟用 OpenRC 的 `local`，腳本放在 `/etc/local.d/*.start`。Ubuntu 建立 `/etc/rc.local` 與自己的 `rc-local.service`；已有的 `/etc/rc.local` 不更動內容。
- **Rationale**: 沿用兩個系統原有的位置。實測：26.04 仍有內建的 `rc-local` 產生器，但它的服務是 `static`；自備服務檔才能明確設為開機啟動，也不受日後移除影響。
- **Alternatives considered**: 自訂一個共同目錄（與系統慣例不同，沒有必要）。

## R14. 移除 cloud-init

- **Decision**:
  - 以 `timeout` 執行 `cloud-init status --wait`，再以剩餘時間作為 `DPkg::Lock::Timeout` 執行移除。總時限預設 600 秒，可用 `PROVISION_WAIT_TIMEOUT` 覆寫。
    超過時停止，不移除。
  - 移除已安裝的 `cloud-init` 與 `cloud-init-base`，再刪除 `/etc/cloud` 與 `/var/lib/cloud`。
  - 保留 `/etc/netplan/50-cloud-init.yaml`、`/etc/sudoers.d/90-cloud-init-users` 與 `/etc/ssh/sshd_config.d/50-cloud-init.conf`。
  - 執行者本身在 cloud-init 的服務內時立即停止，並說明改用 `systemd-run`；`baseline` 在改動系統前就檢查。
- **Rationale**:
  - 保留的三個檔案是主機目前的網路、帳號權限與登入方式，不是 cloud-init 自己的設定；刪除會讓主機連不上。實測移除並重開機後，網路與帳號正常。
  - 實測：26.04 只移除 `cloud-init` 會留下 `cloud-init-base`。
  - 在 `runcmd` 內等待 cloud-init 結束永遠等不到。實測：`runcmd` 的 cgroup 是 `cloud-final.service`（22.04、24.04）或 `cloud-init-main.service`（26.04）；
    在 `runcmd` 以 `systemd-run --no-block` 另開服務時，等待能正常結束。`infra` 的用法見 [contracts/scripts.md](./contracts/scripts.md#infra-首次開機)。
  - 600 秒足夠：實測映像的 cloud-init 在 24 秒內結束；前置讓 cloud-init 約 20 秒、套件鎖約 45 秒後才結束時，
    三個版本合計等待並移除 47 到 48 秒。慢速網路或大量更新仍可能更久，可用 `PROVISION_WAIT_TIMEOUT` 覆寫。
  - 剛安裝 cloud-init 而還沒重開機時，`status --wait` 會一直等它開始；所以這次開機沒有執行、也沒有排隊中的工作時標明「略過」等待。
- **Alternatives considered**: 在 `runcmd` 內略過等待（違反 FR-019）；只停用不移除（違反 FR-019）。

## R15. SSH

- **Decision**:
  - 設定寫在 `/etc/ssh/sshd_config.d/00-provision.conf` 與 `/etc/ssh/ssh_config.d/00-provision.conf`；主設定檔沒有 Include 時補在最前面。
  - 伺服器：`PermitRootLogin no`、`PermitUserEnvironment yes`、`HostKeyAlgorithms +ssh-rsa`、`PubkeyAcceptedAlgorithms +ssh-rsa`。
    用戶端：`StrictHostKeyChecking no` 與相同的兩項演算法。重新載入前以 `sshd -t` 檢查，並以 `sshd -T` 讀回。
    沒有主機金鑰時（建置映像），檢查用的金鑰產生在暫存目錄並以 `-h` 指定，結束時刪除。
  - `ssh.sh` 安裝 `/usr/local/sbin/provision-ssh-keys`：產生缺少的主機金鑰，並為 `/home` 的每個使用者產生 RSA 金鑰與自我授權。
    有服務管理程式時由 `ssh.sh` 立即執行；映像則在容器第一次啟動時自己呼叫。
  - Alpine 帳號的密碼欄以 `!` 開頭時改為 `*`，因為沒有 PAM 的 sshd 會拒絕鎖定的帳號；`*` 仍不能用密碼登入。實測：三層的 Alpine 都能以金鑰登入這樣的帳號。
    只替換開頭的 `!`，後面的雜湊保留。
  - 不更動 `PasswordAuthentication`。
- **Rationale**:
  - sshd 以先出現的值為準，`00-` 才會優先於映像附的設定。實測：三個 Ubuntu 版本與 Alpine 的主設定檔都有 Include；三個 Ubuntu 版本以 ssh-rsa 簽章登入成功，且環境檔生效。
  - 金鑰產生程式裝在映像內，容器啟動時不需連網取用腳本。
  - spec 沒有要求開放密碼登入；雲端映像預設關閉，擅自打開會讓公開預設密碼能從網路使用。US2-5 以 console 登入驗證。
- **實作時的決定**:
  - 讀回設定時不分大小寫：Alpine 3.25 的 OpenSSH 10.6 以 `PermitRootLogin` 這種寫法印出欄位，Ubuntu 是全小寫。
  - 檢查一律使用暫存目錄內的金鑰，四種環境的做法才相同。
  - Ubuntu 啟用 `ssh.socket` 時（22.10 起的預設）沿用它，否則啟用 `ssh.service`；沿用各版本的接聽方式，不改變系統預設。
  - 使用者的金鑰以該使用者的身分產生，才不會經由家目錄內的符號連結改到別的檔案。只有公鑰而沒有私鑰時回報失敗，不覆寫公鑰。
- **不沿用** 舊腳本停用 `pam_limits`、`pam_nologin` 與修改 `/etc/bash.bashrc`：spec 沒有要求。
- **Alternatives considered**: 附加到主設定檔尾端（映像的設定會先生效）；提供獨立的取用腳本產生金鑰（啟動容器時要連網）。

## R16. 鎖定 root 與免密碼 sudo

- **Decision**: 「其他可使用 sudo 的帳號」是管理群組中 root 以外、登入 shell 有效的成員；沒有時停止，不做任何改動。
  sudoers 規則先以 `visudo -c` 檢查再放入 `/etc/sudoers.d/`，並實際以該帳號執行 `sudo -n true` 後才鎖定 root。
  `/etc/shadow` 已是鎖定狀態時不重複執行。
- **Rationale**: 先確認 sudo 可用才鎖定，避免失去管理權。實測：Alpine 重複執行 `passwd -l` 會以 1 結束；Alpine 雲端映像的 `/etc/sudoers` 由 cloud-init 產生，
  只有舊寫法的 `#includedir`，所以要辨認兩種寫法，都沒有時才補上。
- **Alternatives considered**: 解析全部 sudoers 規則（sudo 與 sudo-rs 的輸出不同，不可靠）。只有個別規則而不在管理群組的帳號不計入，結果是停止，偏向安全。

## R17. apt、語系與 netplan

- **apt Decision**: 22.04 寫 `/etc/apt/sources.list`，24.04 起寫 `/etc/apt/sources.list.d/ubuntu.sources`，另一種格式中的 Ubuntu 來源清空；其他第三方檔案不動。
  更新失敗時還原原本的檔案。以 `apt-get --print-uris update` 確認四個來源的元件都啟用且沒有 proposed，以 `apt-config dump` 確認自動更新停用。
  - 理由：兩種格式分別是各版本的預設（實測）。預設鏡射站是 `tw.archive.ubuntu.com`，2026-12-30 確認有 jammy、noble、resolute 的正式版、updates、security 與 backports；
    原本使用 NCHC，更換原因見「仍待確認的項目」。鏡射站用 HTTP，內容由套件庫簽章保證（原則 IX）。
  - 不用 `apt-get indextargets` 讀回：實測 26.04 的 backports 還沒有 main 的套件時，它不列出該元件；`--print-uris` 不連網且全部列出。
  - 不採用舊腳本從 keyserver 自動補金鑰：會信任沒有釘住的金鑰。
- **語系 Decision**: 安裝 `locales`、`language-pack-zh-hant` 與 `keyboard-configuration`，系統預設 `en_US.UTF-8`、鍵盤 `us`；
  `/etc/profile.d/` 依 `SSH_CONNECTION` 設定 `LANG` 與 `LC_ALL`。
  - 理由：SSH 用戶端會送來自己的 `LANG`、`LC_*`（實測 sshd 設定有 `AcceptEnv`），所以 `LC_ALL` 也要設定。有語言套件，訊息才會是中文。
- **netplan Decision**: 以 `netplan get` 找出 `dhcp4: true` 的介面，在 `/etc/netplan/90-provision.yaml` 只寫這些介面的 `dhcp-identifier: mac` 與註解形式的靜態 IP 範本。
  內容不變就略過；有改動時先 `netplan generate`，失敗就還原，再 `netplan apply` 並等到恢復預設路由。
  - 理由：netplan 會合併多個檔案，不必修改原檔。實測三個版本合併後 `ClientIdentifier=mac` 都生效，套用後 SSH 仍可連線。
  - 只宣告 VM：容器內若只寫檔不套用，之後重跑會因「沒有改動」而永遠不套用，所以整支略過。
  - 不採用以 `sed` 修改原檔（舊腳本的做法，依賴縮排與寫法）。

## R18. 實測案例

- **Decision**: 案例定義在 `cases/linux/<發行版>/<名稱>.json`，前置狀態是同目錄的 `<名稱>.setup.sh`；格式見 [contracts/test-cases.md](./contracts/test-cases.md)。
  - 每個案例使用全新的環境，順序是：前置、執行、驗證、執行、驗證、重開機後驗證、登入後驗證。
  - 判斷全部寫在驗證腳本；工具只提供案例名稱、階段與輸出檔的位置。
  - 有案例時，指紋另外納入該腳本的兩個案例檔。沒有案例時，輸入與流程都和 001 相同。
  - 前置腳本是 Bash，而全新的 Alpine 沒有 bash，入口要到執行受測腳本時才補裝；所以工具在執行前置腳本之前先補裝 bash。
  - 登入輸出存檔前去除終端機的控制碼，驗證腳本才能逐行比對。
  - 紀錄仍是每個腳本、環境與系統版本一筆，全部案例通過才是 `pass`。哪個案例失敗只印在畫面，不寫入紀錄。
  - 發佈時比對上一版，連同 `cases/` 一起取出；上一版沒有這個目錄時視為沒有案例。
- **Rationale**: 放在 `linux/` 之外就不影響發佈範圍與副檔名規則。紀錄欄位多一個，`Record(**data)` 就會把舊紀錄當成無效，所以不加欄位。
- **Alternatives considered**: 寫在腳本檔頭（會發佈，也放不下前置狀態）；Python 模組（案例與工具的程式混在一起，難以計算指紋）。

## R19. 實測環境的擴充

- **Decision**:
  - 帶入的值寫成環境內權限 0600 的檔案，由包裝指令載入後再執行，不經過本機或目標的命令列。需要密碼的案例由工具每次隨機產生。
  - VM：有案例的腳本在背景執行，輸出與結束碼寫入檔案，工具重新連線讀取；以開機識別碼改變確認已重開機。
  - 系統容器：`incus restart` 後再等網路就緒。一般容器不支援重開機。
  - 登入：以 `pty` 開終端機。console 是 `login`，SSH 是在目標內連到自己。Ubuntu 的 VM 內以 `script` 包住 `login`。
  - 比較映像：把執行完的容器存成暫時映像，啟動兩個容器各自呼叫指定步驟，再比較 `differs:` 行；映像在結束時刪除。
- **Rationale**: 001 的 VM 與容器層會把變數放在命令列，對密碼不適用。實測：四個版本都能以密碼在 console 登入；26.04 直接用 `sudo login` 沒有輸出，以 `script` 包住後正常。
  實測：暫時性的 Incus 容器可以重新啟動；Alpine 重新啟動 5 秒後還沒有 IPv4，所以要等待。
- **時限**: 有案例時 `--timeout` 是每個案例的時限，沒有案例時的意義不變。
- **Alternatives considered**: 以 guest agent 或序列埠執行（受測腳本會重啟 guest agent；序列埠難以分開輸出）。

## R20. 下載整組的偶發誤判

- **Decision**: `linux/lib/download.sh` 列出舊複本的檔案時，由 `find` 成功後補上的結尾記錄判斷是否完整，不再用 `wait "$!"`。
- **Rationale**: T036 的單元測試偶發失敗，原因在腳本本身：process substitution 的子行程先結束時，bash 5.2 偶爾取不到它的結束碼，完整的舊複本會被誤報為無法讀取。
  只取這段程式各跑 18000 次，修正前失敗 4 次，修正後 0 次；目錄不存在或子目錄不可讀時仍會停止。行為與 001 的契約相同。
- **Alternatives considered**: 測試失敗就重跑（使用者仍會遇到）；寫到暫存檔（要多處理建立與清除）。

## R21. 沒有改動時的結果

- **Decision**（T038、T039）：
  - `ssh`、`boot-scripts`（Ubuntu）與 `network` 依套件、設定檔、帳號、金鑰與服務是否有改動，決定印「成功」或「略過」。
  - 金鑰由 `provision-ssh-keys` 執行前後的檔案指紋判斷；該程式也供映像單獨使用，所以不改變它的輸出。
  - 沒有改動時 `ssh` 仍重新載入 sshd，因為前一次可能寫好設定後就中斷；重新載入不改變狀態，不算改動。
  - 判斷寫在 `lib/ssh.sh` 與各腳本，不放進 `lib/system.sh`，因為後者會讓 25 支腳本的紀錄全部失效。
  - `base` 在沒有服務管理程式時標明「略過」產生 SSH 金鑰（US3-3）。
  - `baseline` 結尾的「成功」維持不變：它表示整趟都已執行完成，各步驟有沒有改動由各腳本自己標明。
- **Rationale**: constitution 原則 VIII 要求沒有做事時寫「略過」，MUST NOT 回報成功。
- **Alternatives considered**: 沒有改動就提早結束（會跳過中斷後的補救，也不會讀回實際狀態）。

## 仍待確認的項目

plan 列出的六項都已在實作時以實測確認，結果寫在 R6、R7、R9、R10、R14 與 R15。
T037 已於 2026-12-30 完成，全部腳本以目前的內容重新實測：

- **鏡射站**：從開發主機一直連不上原本的預設鏡射站 `free.nchc.org.tw`（TCP 逾時，原因不明），管理者決定把預設值改為
  `http://tw.archive.ubuntu.com/ubuntu/`，spec 的 FR-023 已同步修改。預設值寫在 `linux/lib/system.sh`，載入它的 25 支腳本先前的紀錄因此全部失效。
- **做法**：分別執行 `check`、`selftest` 與三層實測，涵蓋 `verify` 的五個步驟；三層以 `test --script` 分批，同時執行。
  理由：各環境互不影響，分批能縮短時間；同時最多 4 個 VM、2 個容器與 2 個系統容器，不超過本機的記憶體。
- **結果**：全部腳本（含示範腳本）在三層、四個系統版本都沒有失敗，宣告支援的 157 個組合都有有效的通過紀錄。
- **之後的修改**：T038、T039 改變內容的 `ssh`、`network`、`base`、`baseline` 與 `ubuntu/boot-scripts.sh` 已重新實測，全部通過（R21）。

實體機沒有實測環境，由維護者確認（見 plan「風險與實作時要確認的事」）。
