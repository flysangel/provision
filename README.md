# provision

在 Linux（Alpine、Ubuntu LTS）主機上安裝軟體與設定系統的腳本。下游是 `images`（建置映像時執行）與 `infra`（VM 首次開機時執行）。
repo 是公開的，取用腳本不需登入。

> **目前還沒有發佈任何版本。下列取用指令在 `0.1.0` 發佈後才能使用。** 文中的 `0.1.0` 是示例版本。
>
> Windows 尚未提供（由 spec 006 加入）。

## 支援的系統

只支援 x86-64：

| 發行版 | 版本 |
|---|---|
| Alpine | 3.25 |
| Ubuntu | 22.04、24.04、26.04 |

其他系統版本、架構，或腳本的發行版與系統不符時，會在改動系統前拒絕執行。

## 取用單支腳本

```text
sh run.sh [-v <版本>] <發行版>/<名稱>.sh [腳本參數...]
sh run.sh --help
```

### 指定版本

入口 `run.sh` 要從同一個版本取得，執行時仍要用 `-v` 指定版本；入口不會從下載網址推得版本。

Alpine：

```sh
wget -O run.sh https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh
sh run.sh -v 0.1.0 alpine/demo-chain.sh
```

Ubuntu（需要已有 curl 與 CA 憑證）：

```sh
curl -fsSL -o run.sh https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh
sh run.sh -v 0.1.0 ubuntu/demo-chain.sh
```

`-v` 接受 `X.Y.Z` 或 `vX.Y.Z`，也可改用環境變數 `PROVISION_VERSION`；兩者都有時以 `-v` 為準，空字串視為沒有指定。

```sh
PROVISION_VERSION=0.1.0 sh run.sh alpine/demo-chain.sh
```

### 最新的已發佈版本

只用於手動執行；下游 MUST 釘住版本。

```sh
wget -O run.sh https://github.com/flysangel/provision/releases/latest/download/run.sh
sh run.sh alpine/demo-chain.sh
```

### 執行時的行為

每趟印出一次版本行，串接的腳本都使用同一個版本：

```text
provision 版本：0.1.0（指定）
provision 版本：0.1.0（自動選）
```

- 缺少 bash、curl 或 CA 憑證時會自動補裝，此時需要 root。腳本本身需要 root 時也一樣。
- 腳本路徑之後的參數與其他環境變數原樣傳給腳本；入口不印出它們，因為可能含有密碼。
- 錯誤寫到 stderr，以 `錯誤：` 開頭。

| 結束碼 | 意義 |
|---|---|
| 0 | 成功 |
| 2 | 用法或版本格式錯誤 |
| 3 | 不支援的系統版本、架構或發行版不符 |
| 4 | 版本不存在、無法得知最新版本、下載失敗、校驗碼不符、該版沒有這支腳本，或無法補裝前置 |
| 5 | `download` 因舊複本有修改、缺少或多出檔案而停止 |
| 其他 | 腳本自己的結束碼 |

腳本也可能回傳 2 到 5；要區分時以 stderr 為準。

## 下游取用

下游 MUST 只取用已發佈且釘住的版本。

### `images`（Dockerfile）

全新的 Ubuntu 容器沒有 curl、wget 與 CA 憑證，要由 `ADD` 放入 `run.sh`：

```dockerfile
ADD https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh /tmp/run.sh
RUN sh /tmp/run.sh -v 0.1.0 ubuntu/demo-chain.sh && rm /tmp/run.sh
```

Alpine 可用相同寫法，腳本路徑改為 `alpine/<名稱>.sh`。供映像建置使用的腳本見[腳本清單](docs/scripts.md)。

### `infra`（VM 首次開機）

以 cloud-init `runcmd` 為例。Alpine 用內建的 `wget`：

```yaml
runcmd:
  - wget -O /root/run.sh https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh && sh /root/run.sh -v 0.1.0 alpine/demo-chain.sh
```

Ubuntu cloud image 用 `curl`：

```yaml
runcmd:
  - curl -fsSL -o /root/run.sh https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh && sh /root/run.sh -v 0.1.0 ubuntu/demo-chain.sh
```

## 下載整組

在對應發行版的受支援系統上執行。沿用上面取得的 `run.sh`：

```sh
sh run.sh -v 0.1.0 download ubuntu
sh run.sh -v 0.1.0 download alpine
```

結果放在目前目錄的 `provision-<發行版>/`，`.sh` 檔都有執行權限，可直接執行：

```sh
./provision-ubuntu/ubuntu/demo-base.sh
```

直接執行時使用下載時的版本；指定不同的版本會停止。

再次下載時，未修改的舊複本會直接換新。舊複本有修改、缺少或多出檔案時，以結束碼 5 停止並逐一列出。
確定要覆蓋（目錄內的修改與多出的檔案都會消失）才加 `--force`：

```sh
sh run.sh -v 0.1.0 download ubuntu --force
```

下載或替換失敗時，原有的目錄維持原狀。

## 系統設定

### 一鍵基準

以 root 執行，把主機一次設定到可用的狀態：常用工具、`bigred` 使用者、網路、校時、SSH 與 sudo 等。

```sh
sh run.sh -v 0.1.0 ubuntu/baseline.sh
sh run.sh -v 0.1.0 alpine/baseline.sh
```

- 可重複執行；中途失敗時，排除原因後重跑即可。
- 會停用 swap。需要 swap 時，完成後另外執行 `swap-on.sh`。
- 會鎖定 root 密碼並禁止 root 以 SSH 登入，之後以 `bigred` 或其他可使用 sudo 的帳號管理。
- Ubuntu 會移除 cloud-init，首次開機時的寫法見[下文](#首次開機infra)。

每個項目也可單獨執行，例如 `ubuntu/time.sh`，見[腳本清單](docs/scripts.md)。

腳本會判斷執行環境（沒有服務管理程式的容器、系統容器、VM、實體機），不適用的步驟印出 `略過：` 與原因後繼續。

### 帶入值

只接受環境變數；有任何命令列參數時會停止。值不合規則時，會在改動系統前停止。

| 環境變數 | 預設值 | 規則 |
|---|---|---|
| `PROVISION_BIGRED_PASSWORD` | `bigred`（只在建立帳號時使用） | 不得為空或含換行 |
| `PROVISION_TIMEZONE` | `Asia/Taipei` | `/usr/share/zoneinfo` 內的檔案，不得含 `..` 或以 `/` 開頭 |
| `PROVISION_NTP_SERVER` | `tock.stdtime.gov.tw` | 一個主機名稱或 IP |
| `PROVISION_APT_MIRROR` | `http://tw.archive.ubuntu.com/ubuntu/` | 只用於 Ubuntu；`http://` 或 `https://` 開頭，不含空白 |
| `PROVISION_DNS` | `168.95.1.1 8.8.8.8` | 只用於 Alpine；以空白分隔的 IP，或 `dhcp` |
| `PROVISION_WAIT_TIMEOUT` | `600` | 等待 cloud-init 與套件管理的總秒數，正整數 |

密碼以外的變數為空字串時，視為沒有指定。

### `bigred` 的密碼

> **預設密碼 `bigred` 是公開的。** 建立帳號時 SHOULD 帶入自己的密碼，否則 MUST 儘快更改。

仍是預設密碼時，腳本輸出的最後一行與每次互動登入 `bigred` 都會提醒。以 `bigred` 登入後執行 `passwd` 更改，提醒就會消失。
帳號已存在時，沒有帶入密碼就不會改動密碼。

以一般使用者執行時，先 `export` 再用 `--preserve-env` 傳入：

```sh
read -rs PROVISION_BIGRED_PASSWORD && export PROVISION_BIGRED_PASSWORD
sudo --preserve-env=PROVISION_BIGRED_PASSWORD sh run.sh -v 0.1.0 ubuntu/baseline.sh
```

已在 root shell 時，第一行相同，第二行不需要 `sudo`。MUST NOT 寫成 `sudo 變數=值 ...`，密碼會出現在行程清單。

### 建置映像（`images`）

`baseline.sh` 不供映像建置使用，改為逐支執行。Alpine 沒有 `locale`：

```dockerfile
ADD https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh /tmp/run.sh
RUN for name in base bigred time locale ssh sudo; do \
      sh /tmp/run.sh -v 0.1.0 "ubuntu/$name.sh" || exit 1; \
    done && rm /tmp/run.sh
```

映像內不含 SSH 金鑰。使用 SSH 的映像 MUST 在容器第一次啟動時、sshd 啟動之前，以 root 執行下列指令；它不需網路，也不覆寫既有金鑰：

```sh
/usr/local/sbin/provision-ssh-keys
```

密碼 MUST NOT 以 `ENV` 或 `ARG` 帶入，因為會留在映像的歷史紀錄。改用 secret，並在同一個 `RUN` 內讀入變數；上例的 `RUN` 改為：

```dockerfile
RUN --mount=type=secret,id=bigred_password,required=true \
    export PROVISION_BIGRED_PASSWORD="$(cat /run/secrets/bigred_password)" && \
    for name in base bigred time locale ssh sudo; do \
      sh /tmp/run.sh -v 0.1.0 "ubuntu/$name.sh" || exit 1; \
    done && rm /tmp/run.sh
```

建置時以 `--secret id=bigred_password,src=<密碼檔>` 提供。

### 首次開機（`infra`）

先由 `infra` 建立 `/root/provision.env`，內容是 `PROVISION_BIGRED_PASSWORD=<值>`，權限 MUST 為 0600，用完由 `infra` 刪除。

Ubuntu 的 `baseline.sh` 與 `cloud-init-remove.sh` 會等 cloud-init 結束，而 `runcmd` 本身就是 cloud-init 的一部分，
所以直接在 `runcmd` 內執行會立即失敗。改以 `systemd-run` 另開服務：

```yaml
runcmd:
  - curl -fsSL -o /root/run.sh https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh
  - [systemd-run, --no-block, --unit=provision-baseline,
     --property=EnvironmentFile=/root/provision.env, sh, /root/run.sh, -v, "0.1.0", ubuntu/baseline.sh]
```

`runcmd` 不會等它完成；結果以 `systemctl status provision-baseline` 或 `journalctl -u provision-baseline` 查看。

Alpine 的 `baseline.sh` 不等 cloud-init，可直接在 `runcmd` 內執行：

```yaml
runcmd:
  - wget -O /root/run.sh https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh
  - export PROVISION_BIGRED_PASSWORD="$(cut -d= -f2- /root/provision.env)" && sh /root/run.sh -v 0.1.0 alpine/baseline.sh
```

## 腳本

現有腳本見[腳本清單](docs/scripts.md)。

新增腳本時依[腳本與驗證腳本的約定](specs/001-access-release-verify/contracts/script-contract.md)撰寫，然後更新索引並檢查：

```sh
uv run python -m tools index
uv run python -m tools check
```

## 維護

指令都從專案根目錄執行。

前置：

- 必要：`uv`、`git`、`bash`、`shellcheck`、`shfmt`、`gh`。
- 實測：Podman、Incus、QEMU（`qemu-system-x86_64`、`qemu-img`）與可讀寫的 `/dev/kvm`、`cloud-localds`、OpenSSH 用戶端（`ssh`、`ssh-keygen`）。

| 指令 | 用途 |
|---|---|
| `uv run python -m tools doctor` | 檢查開發環境，不安裝任何東西 |
| `uv run python -m tools check` | 離線檢查 |
| `uv run python -m tools selftest` | 驗證工具的自我檢查，不使用網路、容器或 VM |
| `uv run python -m tools test <環境> [--script <路徑>]... [--timeout <秒>]` | 一層實測 |
| `uv run python -m tools verify [--timeout <秒>]` | 依序執行 `check`、`selftest` 與三層實測，任一步失敗就中止 |
| `uv run python -m tools index` | 產生索引與腳本清單 |
| `uv run python -m tools affected` | 列出相對於上一版受影響的腳本 |
| `uv run python -m tools release <版本> [--breaking <說明>]... [--dry-run]` | 核對並發佈 |

結束碼：0 為成功，1 為檢查、實測或核對未通過，2 為用法錯誤。

- `<環境>` 是 `container`、`system-container` 或 `vm`。
- `--script` 的路徑例如 `ubuntu/demo-base.sh`；沒有指定時測全部腳本。
- `--timeout` 是每支腳本在每個系統版本的總時限（含建立環境），預設容器 600 秒、系統容器 900 秒、VM 1800 秒；有案例定義的腳本則是每個案例的時限。
- 案例定義放在 `cases/linux/<發行版>/`：`<名稱>.json` 與選用的前置腳本 `<名稱>.setup.sh`，格式見[實測案例](specs/002-linux-system-settings/contracts/test-cases.md)。不會發佈。
- 實測結果寫入 `records/`。紀錄只由 `test`（含 `verify`）產生，MUST NOT 手動建立或修改。

單元測試：

```sh
uv run python -m unittest discover -s tests -t .
```

## 發佈步驟

1. 修改腳本。新增、移除腳本或改了檔頭時，執行 `uv run python -m tools index`。
2. 離線檢查：

   ```sh
   uv run python -m tools check
   ```

3. 實測受影響的腳本：
   - 有改動的腳本，以及直接或間接串接它的腳本。
   - 改到 `run.sh` 或 `lib/common.sh` 時是全部腳本；改到其他 `lib/` 檔案時，是載入它的腳本，以及直接或間接串接那些腳本的腳本。
   - 改到案例定義或前置腳本時，是該案例的腳本。

   執行 `verify` 測全部，或用 `test` 逐層測指定腳本；腳本宣告的每種環境都要通過：

   ```sh
   uv run python -m tools verify
   uv run python -m tools test container --script ubuntu/demo-chain.sh
   ```

4. commit `records/` 的紀錄。
5. 合併到 `main`。工作目錄要乾淨，且 `HEAD` 等於 `origin/main`。
6. 列出受影響的腳本，並只做核對：

   ```sh
   uv run python -m tools affected
   uv run python -m tools release 0.1.0 --dry-run
   ```

7. 發佈（以 `gh` 建立 Release 並標為最新）：

   ```sh
   uv run python -m tools release 0.1.0
   ```

   有不相容的改動時加上 `--breaking`，可重複：

   ```sh
   uv run python -m tools release <版本> --breaking "<說明>"
   ```

版本規則：

- 格式是 `X.Y.Z`，各段不得有多餘的前導 0，不支援預先發佈版。
- MUST 大於上一版，且該 tag 尚未存在。
- 上一版主版號不小於 1 且有 `--breaking` 時，主版號 MUST 增加。
- 已發佈的版本 MUST NOT 修改。

無法得知上一版時（例如無法連網），核對會失敗。

## 下載例外

直接下載的檔案固定版本並比對校驗碼；例外見[下載例外清單](docs/download-exceptions.md)。
