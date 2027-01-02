# provision

在 Linux（Alpine、Ubuntu LTS）主機上安裝軟體與設定系統，以及設定 Windows 的腳本。下游是 `images`（建置映像時執行）與 `infra`（VM 首次開機時執行）。
repo 是公開的，取用腳本不需登入。

> **本文的用法適用 `0.2.0` 以後的版本。** `0.1.0` 與 `0.1.1` 只有示範腳本（`demo-*.sh`），沒有其他 Linux 腳本與 Windows 腳本。
> 文中的 `0.2.0` 是示例版本；已發佈的版本見 [Releases](https://github.com/flysangel/provision/releases)。
>
> Windows 的用法見 [Windows 系統設定](#windows-系統設定)。

## 支援的系統

只支援 x86-64：

| 系統 | 版本 |
|---|---|
| Alpine | 3.25 |
| Ubuntu | 22.04、24.04、26.04 |
| Windows Server | 2022、2025（Standard、Datacenter，含桌面體驗；不支援 Server Core） |
| Windows | 10 22H2、11 24H2（Pro、Enterprise、Education） |

其他系統版本、架構，或腳本的發行版與系統不符時，會在改動系統前拒絕執行。

Windows 需要內建的 64 位元 Windows PowerShell 5.1（不支援 PowerShell 7），並以系統管理員或 SYSTEM 執行。四個 Windows 版本都已在 VM 實測。

## 取用單支腳本

```text
sh run.sh [-v <版本>] <發行版>/<名稱>.sh [腳本參數...]
sh run.sh --help
```

### 指定版本

入口 `run.sh` 要從同一個版本取得，執行時仍要用 `-v` 指定版本；入口不會從下載網址推得版本。

Alpine：

```sh
wget -O run.sh https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh
sh run.sh -v 0.2.0 alpine/demo-chain.sh
```

Ubuntu（需要已有 curl 與 CA 憑證）：

```sh
curl -fsSL -o run.sh https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh
sh run.sh -v 0.2.0 ubuntu/demo-chain.sh
```

`-v` 接受 `X.Y.Z` 或 `vX.Y.Z`，也可改用環境變數 `PROVISION_VERSION`；兩者都有時以 `-v` 為準，空字串視為沒有指定。

```sh
PROVISION_VERSION=0.2.0 sh run.sh alpine/demo-chain.sh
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
provision 版本：0.2.0（指定）
provision 版本：0.2.0（自動選）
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
ADD https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh /tmp/run.sh
RUN sh /tmp/run.sh -v 0.2.0 ubuntu/demo-chain.sh && rm /tmp/run.sh
```

Alpine 可用相同寫法，腳本路徑改為 `alpine/<名稱>.sh`。供映像建置使用的腳本見[腳本清單](docs/scripts.md)。

### `infra`（VM 首次開機）

以 cloud-init `runcmd` 為例。Alpine 用內建的 `wget`：

```yaml
runcmd:
  - wget -O /root/run.sh https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh && sh /root/run.sh -v 0.2.0 alpine/demo-chain.sh
```

Ubuntu cloud image 用 `curl`：

```yaml
runcmd:
  - curl -fsSL -o /root/run.sh https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh && sh /root/run.sh -v 0.2.0 ubuntu/demo-chain.sh
```

## 下載整組

在對應發行版的受支援系統上執行。沿用上面取得的 `run.sh`：

```sh
sh run.sh -v 0.2.0 download ubuntu
sh run.sh -v 0.2.0 download alpine
```

結果放在目前目錄的 `provision-<發行版>/`，`.sh` 檔都有執行權限，可直接執行：

```sh
./provision-ubuntu/ubuntu/demo-base.sh
```

直接執行時使用下載時的版本；指定不同的版本會停止。

再次下載時，未修改的舊複本會直接換新。舊複本有修改、缺少或多出檔案時，以結束碼 5 停止並逐一列出。
確定要覆蓋（目錄內的修改與多出的檔案都會消失）才加 `--force`：

```sh
sh run.sh -v 0.2.0 download ubuntu --force
```

下載或替換失敗時，原有的目錄維持原狀。

## 系統設定

### 一鍵基準

以 root 執行，把主機一次設定到可用的狀態：常用工具、`bigred` 使用者、網路、校時、SSH 與 sudo 等。

```sh
sh run.sh -v 0.2.0 ubuntu/baseline.sh
sh run.sh -v 0.2.0 alpine/baseline.sh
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
sudo --preserve-env=PROVISION_BIGRED_PASSWORD sh run.sh -v 0.2.0 ubuntu/baseline.sh
```

已在 root shell 時，第一行相同，第二行不需要 `sudo`。MUST NOT 寫成 `sudo 變數=值 ...`，密碼會出現在行程清單。

### 建置映像（`images`）

`baseline.sh` 不供映像建置使用，改為逐支執行。Alpine 沒有 `locale`：

```dockerfile
ADD https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh /tmp/run.sh
RUN for name in base bigred time locale ssh sudo; do \
      sh /tmp/run.sh -v 0.2.0 "ubuntu/$name.sh" || exit 1; \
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
      sh /tmp/run.sh -v 0.2.0 "ubuntu/$name.sh" || exit 1; \
    done && rm /tmp/run.sh
```

建置時以 `--secret id=bigred_password,src=<密碼檔>` 提供。

### 首次開機（`infra`）

先由 `infra` 建立 `/root/provision.env`，內容是 `PROVISION_BIGRED_PASSWORD=<值>`，權限 MUST 為 0600，用完由 `infra` 刪除。

Ubuntu 的 `baseline.sh` 與 `cloud-init-remove.sh` 會等 cloud-init 結束，而 `runcmd` 本身就是 cloud-init 的一部分，
所以直接在 `runcmd` 內執行會立即失敗。改以 `systemd-run` 另開服務：

```yaml
runcmd:
  - curl -fsSL -o /root/run.sh https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh
  - [systemd-run, --no-block, --unit=provision-baseline,
     --property=EnvironmentFile=/root/provision.env, sh, /root/run.sh, -v, "0.2.0", ubuntu/baseline.sh]
```

`runcmd` 不會等它完成；結果以 `systemctl status provision-baseline` 或 `journalctl -u provision-baseline` 查看。

Alpine 的 `baseline.sh` 不等 cloud-init，可直接在 `runcmd` 內執行：

```yaml
runcmd:
  - wget -O /root/run.sh https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh
  - export PROVISION_BIGRED_PASSWORD="$(cut -d= -f2- /root/provision.env)" && sh /root/run.sh -v 0.2.0 alpine/baseline.sh
```

## 容器與 Kubernetes

下列指令以 root 執行。腳本不接受參數；Alpine 把路徑的 `ubuntu/` 改為 `alpine/`。
個別腳本與可否供映像建置使用，見[腳本清單](docs/scripts.md)。

### 容器引擎

```sh
sh run.sh -v 0.2.0 ubuntu/docker.sh
sh run.sh -v 0.2.0 ubuntu/podman.sh
```

- `docker.sh` 安裝 Docker 與 Compose（Ubuntu 另含 buildx），啟動服務並設為開機啟動。
- `podman.sh` 安裝 Podman、skopeo、buildah 與 catatonit，並設定核心模組與資源上限。它也會停用 swap 與 IPv6。
- 先裝 Docker 再裝 Podman 時，若出現 `注意：`，重開機後 Podman 的容器才能連到外部。

### Kubernetes 節點

```sh
sh run.sh -v 0.2.0 ubuntu/kubernetes.sh
```

- 只準備節點：安裝 CRI-O、kubeadm、kubelet、kubectl 與 etcd 客戶端並完成設定。
- **不建立叢集，也不加入叢集。** 完成後自行執行 `kubeadm init` 或 `kubeadm join`；在那之前 kubelet 反覆重新啟動屬於正常。
- 會停用 swap 與 IPv6。
- 原有單獨安裝的 `/usr/local/bin/kubectl` 會移除，改用節點套件的 kubectl。

#### 指定節點次版本

環境變數 `PROVISION_KUBERNETES_VERSION`，只用於 `kubernetes.sh`。以一般使用者執行時，先 `export` 再用 `--preserve-env` 傳入：

```sh
export PROVISION_KUBERNETES_VERSION=1.36
sudo --preserve-env=PROVISION_KUBERNETES_VERSION sh run.sh -v 0.2.0 ubuntu/kubernetes.sh
```

已在 root shell 時，第一行相同，第二行不需要 `sudo`。

- 格式是 `1.N`，不含 `v` 與修補版本。沒有指定或空字串時用這一版 provision 的預設（目前是 `1.37`）。
- Ubuntu 可用上游套件來源同時提供 Kubernetes 與 CRI-O 的次版本。
- Alpine 只能用 `/etc/apk/repositories` 穩定版套件庫內的次版本（需要 `community`）；沒有時列出可用的次版本。edge 套件庫有目標次版本的套件時也會停止。
- 沒有要裝的版本時停止，不改用其他版本。
- 節點已是目標次版本時不更動修補版本；缺少的節點套件會補上。
- 節點是別的次版本時，沒有指定就停止；明確指定才更換。升級順序與排空節點由呼叫端負責。
- 其他工具的版本由 provision 固定，不能指定；要換版本就換 provision 的版本。

### Kubernetes 工具

```sh
sh run.sh -v 0.2.0 ubuntu/k8s-tools.sh
sh run.sh -v 0.2.0 ubuntu/kubectl.sh
```

- `k8s-tools.sh` 依序安裝 kind、kubectl、krew、kustomize、kube-linter、helm 與 hadolint，任一失敗就停止。
- virtctl 與 vcluster 不在整組內，要執行 `virtctl.sh`、`vcluster.sh`。其他工具也都有同名的腳本可單獨安裝。
- 已是目標版本時略過；是別的版本時直接換掉，不留備份。
- `kubectl.sh` 另設定 bash 補全。主機已有節點套件的 kubectl 時略過。
- `krew.sh` 會一併執行 `kubectl.sh` 並安裝 git，為 root 與每個 `/home` 使用者安裝 krew。重新登入後執行路徑才生效；新增使用者後重跑即可。
- `kind.sh` 只安裝 kind，不安裝 Podman。有服務管理程式且已有 Podman 時，另建立名為 `kind` 的容器網路，否則略過；需要時先執行 `podman.sh`。

### 環境的限制

| 環境或腳本 | 限制 |
|---|---|
| 沒有服務管理程式（例如建置映像） | 軟體與設定檔照樣就位，其餘步驟標明「略過」，以 0 結束 |
| 系統容器中的 Docker | 可安裝並啟動服務；能否執行容器由主機設定決定，不在驗證範圍 |
| 系統容器中的 `kubernetes.sh` | MUST 允許巢狀（Incus 為 `security.nesting=true`），否則失敗 |
| 系統容器中已有 Podman 時的 `kind.sh` | 同上 |
| `podman.sh`、`kubernetes.sh` | 串接 `swap-off.sh` 與 `network.sh`，會停用 swap 與 IPv6（swap 只在 VM 與實體機停用） |

## 開發工具

下列腳本以 root 執行，不接受參數；Alpine 把路徑的 `ubuntu/` 改為 `alpine/`。

```sh
sh run.sh -v 0.2.0 ubuntu/nodejs.sh
```

| 名稱 | 發行版 | 內容 |
|---|---|---|
| `nodejs.sh` | Ubuntu、Alpine | Node.js 與 npm，並關閉 npm 的 fund 與 audit 訊息 |
| `gemini-cli.sh` | Ubuntu、Alpine | Gemini CLI；串接 `nodejs.sh` |
| `openjdk-11.sh` | Ubuntu、Alpine | OpenJDK 11，不更動既有的預設 `java` |
| `openjdk-8.sh` | Ubuntu、Alpine | OpenJDK 8，不更動既有的預設 `java` |
| `go-task.sh` | Ubuntu、Alpine | go-task（命令是 `task`）與 bash 補全；可供映像建置使用 |
| `go.sh` | Ubuntu | Go，並設定所有使用者的 `PATH` |
| `python3.sh` | Ubuntu | Python 3、pip、虛擬環境與編譯 C 擴充所需的套件 |
| `hadoop-build.sh` | Ubuntu | 編譯 Hadoop 原生程式碼的工具與函式庫；串接 `openjdk-8.sh` |

- 版本不能指定；要換版本就換 provision 的版本。
- go-task、Gemini CLI 與 Go 的版本固定，見 [`linux/lib/dev-tools.sh`](linux/lib/dev-tools.sh)。重跑時已是同一版就略過，是別的版本就換掉，不留備份。
- Node.js 是別的主版時會更換。`PATH` 中先找到別處的 `node`，或其他來源檔已有同一個 NodeSource 套件來源時，`nodejs.sh` 在改動系統前停止。
- `go.sh` 寫入的 `PATH` 設定在重新登入後生效。

### 使用上的限制

- **預設的 java**：保留既有預設時會把它固定。要改用另一版時，Ubuntu 用 `update-alternatives --config java`；
  Alpine 修改 `/usr/lib/jvm/forced-jvm` 的連結後執行 `apk fix --reinstall java-common`。
- **Hadoop**：預設的 `java` 不是 8 時，編譯前設定 `JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64`。
  22.04 的 Protocol Buffers 比 Hadoop 3.4.2 要求的舊，見 [research.md](specs/004-linux-dev-tools/research.md) R9。
- **pip**：在虛擬環境以外安裝套件會被拒絕。22.04 的 `pip download` 也需要虛擬環境。
- **Gemini CLI**：不會自動更新；登入與金鑰由使用者自己處理，腳本不寫入任何憑證。

## Ubuntu 桌面

只有 Ubuntu。下列腳本以 root 執行，不接受參數。

### 桌面

```sh
sh run.sh -v 0.2.0 ubuntu/lxqt.sh
sh run.sh -v 0.2.0 ubuntu/xfce.sh
```

- `lxqt.sh` 安裝 LXQt、遠端桌面、注音輸入法與[勾選安裝器](#勾選安裝器)。
- `xfce.sh` 安裝 XFCE、遠端桌面、注音輸入法與 Firefox。
- 兩者都會先執行[一鍵基準](#一鍵基準)，所以它的行為同樣適用，例如 Ubuntu 會移除 cloud-init。
- 完成後以遠端桌面（RDP，連接埠 3389）登入，按 Ctrl+Space 切換注音。
- 兩種桌面都安裝時，遠端登入的是後安裝的那一個。

### 桌面的帶入值

只接受環境變數。值不合規則時，會在改動系統前停止。

| 環境變數 | 用於 | 預設值 | 規則 |
|---|---|---|---|
| `PROVISION_RDP_USER` | `lxqt.sh`、`xfce.sh` | `bigred` | 符合 `[a-z_][a-z0-9_-]{0,31}`；不是 `root`；帳號已存在時 UID 為 1000 到 59999 |
| `PROVISION_RDP_PASSWORD` | `lxqt.sh`、`xfce.sh` | 公開的預設值 `bigred`（只在建立帳號時使用） | 不得為空或含換行；使用者是 `bigred` 時不得與 `PROVISION_BIGRED_PASSWORD` 不同 |
| `PROVISION_RESET_SETTINGS` | `lxqt.sh`、`xfce.sh`、`chrome.sh`、`vscode.sh` | 不重設使用者已有的設定 | 只接受 `yes` |
| `PROVISION_CHROME_IGNORE_CERT_ERRORS` | `chrome.sh` | 檢查網站憑證 | 只接受 `yes` |

`lxqt.sh` 與 `xfce.sh` 也接受[一鍵基準的全部變數](#帶入值)。

### 遠端桌面的密碼

> **預設密碼 `bigred` 是公開的。** 建立帳號時 SHOULD 帶入自己的密碼，否則 MUST 儘快更改。

- 仍是預設密碼時，腳本輸出的結尾、該使用者每次互動登入（console、SSH）與登入圖形桌面時都會提醒。執行 `passwd` 更改後就不再提醒。
- 帳號已存在時，沒有帶入密碼就不會改動密碼。
- 使用者是 `bigred` 時，它與 [`PROVISION_BIGRED_PASSWORD`](#bigred-的密碼) 是同一個密碼，帶其中一個即可。

以一般使用者執行時，先 `export` 再用 `--preserve-env` 傳入：

```sh
read -rs PROVISION_RDP_PASSWORD && export PROVISION_RDP_PASSWORD
sudo --preserve-env=PROVISION_RDP_PASSWORD sh run.sh -v 0.2.0 ubuntu/lxqt.sh
```

已在 root shell 時，第一行相同，第二行不需要 `sudo`。MUST NOT 把密碼寫在 `sudo` 後面。

### 桌面軟體

```sh
sh run.sh -v 0.2.0 ubuntu/chrome.sh
```

| 名稱 | 內容 |
|---|---|
| `chrome.sh` | Google Chrome、受管原則與擴充功能 |
| `vscode.sh` | VS Code、LXGW WenKai TC 字型、擴充功能與預設設定 |
| `intellij-idea.sh` | IntelliJ IDEA |
| `gitkraken.sh` | GitKraken |
| `lens.sh` | Lens |
| `postman.sh` | Postman |
| `gpicview.sh` | gpicview 圖片檢視器 |
| `vlc.sh` | VLC 媒體播放器 |
| `libreoffice.sh` | LibreOffice 與正體中文介面、說明 |

- 每支都可單獨執行，不串接桌面，也不供映像建置使用。沒有桌面的主機可以安裝，但無法開啟。
- 重跑時，已就位的項目會略過。
- Chrome、Lens、GitKraken 與 Postman 只有最新版可用，見[下載例外清單](docs/download-exceptions.md)。
- IntelliJ IDEA 與字型的版本固定，見 [`linux/lib/desktop-apps.sh`](linux/lib/desktop-apps.sh)。

### 勾選安裝器

由 `lxqt.sh` 安裝。從選單開啟「Provision 安裝器」，勾選項目後依序執行。

- 使用者需要可用 `sudo`（不需密碼）。
- 視窗標題顯示使用的版本。
- 安裝 LXQt 時指定了版本，安裝器固定使用該版本；否則每次開啟時使用最新的已發佈版本。

### 桌面的映像建置

`lxqt.sh` 與 `xfce.sh` 可供映像建置使用：

```dockerfile
ADD https://github.com/flysangel/provision/releases/download/v0.2.0/run.sh /tmp/run.sh
RUN sh /tmp/run.sh -v 0.2.0 ubuntu/lxqt.sh && rm /tmp/run.sh
```

映像內不含遠端桌面的 TLS 與 RSA 私鑰。使用遠端桌面的映像 MUST 在容器第一次啟動時、xrdp 啟動之前，以 root 執行下列指令；它不需網路，也不覆寫既有金鑰：

```sh
/usr/local/sbin/provision-desktop-keys
```

啟動 D-Bus、`xrdp-sesman` 與 `xrdp` 由映像負責。SSH 金鑰與密碼的處理同[建置映像](#建置映像images)：
密碼以 secret 帶入（變數可用 `PROVISION_RDP_PASSWORD`），MUST NOT 以 `ENV` 或 `ARG` 帶入。

### 桌面的首次開機

與 `baseline.sh` 相同，MUST NOT 直接在 `runcmd` 內執行。做法見[首次開機](#首次開機infra)，把腳本換成 `ubuntu/lxqt.sh` 或 `ubuntu/xfce.sh`；
`/root/provision.env` 的密碼變數可用 `PROVISION_RDP_PASSWORD`。

### 使用上的限制

- **之後才建立的使用者**：沒有預設設定，要再執行一次腳本。
- **VS Code 擴充功能**：只在第一次放入設定時安裝；`exiasr.hadolint` 需要另外安裝 hadolint（`ubuntu/hadolint.sh`）。
- **Chrome 的憑證旗標**：只影響從選單開啟的 Chrome；不帶 `PROVISION_CHROME_IGNORE_CERT_ERRORS` 重跑就恢復檢查。
- **既有的套件庫**：主機已由其他方式加入相同的套件庫時，腳本會停止並寫明檔案，由使用者決定是否移除。
- **重設設定**：重設 Chrome 或 VS Code 會刪除該使用者的全部內容（例如書籤、擴充功能與設定）。執行前要先關閉軟體。

## Windows 系統設定

> 腳本已在四個支援的 Windows 版本實測。`0.2.0` 以後的版本才有 Windows 腳本；文中的 `0.2.0` 是示例版本。

項目依套用順序如下，內容見[腳本清單](docs/scripts.md#windows)。腳本不等待操作，也不會自行重開機。

| 項目 | 整批執行 | 適用的系統 |
|---|---|---|
| `7zip`、`system-tweaks`、`tls`、`ipv6`、`power`、`openssh`、`windows-update` | 預設開啟 | 全部 |
| [`logon-settings`](#登入設定與隱藏關機選項)、[`accounts`](#帳號)、[`hide-shutdown`](#登入設定與隱藏關機選項) | 預設開啟 | 全部 |
| [`termwrap`](#windows-1011termwrap) | 預設關閉 | Windows 10／11 |
| [`rds-host`](#windows-server遠端桌面工作階段主機)（需要重開機） | 預設關閉 | Windows Server |

> **整批套用預設會建立管理帳號 `bigred` 並開啟遠端桌面，沒有帶入密碼時使用公開的預設密碼 `Provision-2026`。**
> 改掉之前，任何連得到這台機器的人都能用它登入並管理機器。密碼的帶入方式見[帳號](#帳號)。

指令都在系統管理員的 PowerShell 執行，並先切換到要存放檔案的資料夾。

### 單項取用

指定版本時，下載網址與 `-Version` 都要寫；腳本不會從網址推得版本：

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -UseBasicParsing -Uri https://github.com/flysangel/provision/releases/download/v0.2.0/power.ps1 -OutFile power.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File power.ps1 apply -Version 0.2.0
```

最新的已發佈版本只用於手動執行：

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -UseBasicParsing -Uri https://github.com/flysangel/provision/releases/latest/download/power.ps1 -OutFile power.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File power.ps1 apply
```

- 動作是 `apply` 或 `restore`，省略時為 `apply`。
- 版本的格式與 `PROVISION_VERSION` 的規則同 [Linux](#指定版本)，以 `-Version` 優先。

### 整批套用

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -UseBasicParsing -Uri https://github.com/flysangel/provision/releases/download/v0.2.0/provision.ps1 -OutFile provision.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File provision.ps1 apply -Version 0.2.0
```

只執行部分項目：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File provision.ps1 apply -Only 'power,openssh' -Version 0.2.0
```

- 沒有 `-Only` 時依 `flags.json` 執行，`termwrap` 與 `rds-host` 預設關閉。順序固定，與 `-Only` 的寫法無關。
- 一項失敗時仍執行其他項目；結尾列出每項成功、略過或失敗與原因，有任何失敗時結束碼為 1。
- 密碼與授權的提醒印在整趟輸出的最後。

### 下載整包

沿用上面取得的 `provision.ps1`，結果放在目前目錄的 `provision-windows\`：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File provision.ps1 download -Version 0.2.0
powershell.exe -NoProfile -ExecutionPolicy Bypass -File provision-windows\provision.ps1 apply
```

- 整包內的腳本使用下載時的版本，不再下載 provision 的檔案；指定不同的版本會停止。
- 離線時仍有項目需要連網，見 [Windows 的限制](#windows-的限制)。
- 整包內 `flags.json` 的項目改成 `false`，整批套用與還原就會略過它；改成 `true` 則會執行。有 `-Only` 時不看旗標。
- 舊複本有修改（包含 `flags.json`）、缺少或多出檔案時，再次下載會以結束碼 5 停止並逐一列出。確定要覆蓋才加 `-Force`：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File provision.ps1 download -Version 0.2.0 -Force
```

### 勾選選單

```powershell
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest -UseBasicParsing -Uri https://github.com/flysangel/provision/releases/download/v0.2.0/menu.ps1 -OutFile menu.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File menu.ps1 -Version 0.2.0
```

- 以預設瀏覽器開啟本機網頁後，腳本就結束。第一次使用 Edge 時要先完成它的首次設定。勾選項目並選擇套用或還原，再把產生的指令貼到系統管理員的 PowerShell 執行。
- 選單本身不改動系統，不需要系統管理員權限。網頁檔留在使用者的暫存目錄，複製指令後可以刪除。
- 只列出適用目前系統的項目。勾選 `termwrap` 套用時要另外確認授權風險，沒有確認時指令不含它。
- 選單沒有輸入密碼的欄位；要指定密碼時，先[設定環境變數](#帳號)再執行指令。
- SSH 工作階段等沒有圖形介面的環境不能使用選單：腳本印出整批指令，以結束碼 1 結束。

### 還原

把動作換成 `restore`，單項與整批都可以：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File power.ps1 restore -Version 0.2.0
powershell.exe -NoProfile -ExecutionPolicy Bypass -File provision.ps1 restore -Version 0.2.0
```

- 設回第一次套用前的值，不是一律改成 Windows 預設值。沒有套用過或已還原的項目會略過。
- 整批還原的順序與套用相反，使用同一份旗標。以 `-Only` 開啟過的 `termwrap` 或 `rds-host`，還原時也要用 `-Only` 指定，否則會因旗標關閉而略過。
- 不移除套用前就有的軟體。
- 原值記在 `%ProgramData%\provision\state\` 與登錄 `HKLM\SOFTWARE\provision`，還原前不要刪除。
- 記錄遺失或損壞時，改用該 Windows 版本的預設值並說明。

### Windows 的帶入值

只接受環境變數。值不正確時在改動系統前停止，結束碼為 2。

| 環境變數 | 用於 | 規則 |
|---|---|---|
| `PROVISION_ACCOUNTS` | `accounts` | [帳號清單](#帳號)；沒有設定或空字串時只建立 `bigred` |
| `PROVISION_<帳號>_PASSWORD` | `accounts` | 該帳號的密碼，例如 `PROVISION_BIGRED_PASSWORD`；空字串，或帳號不在清單內，都是錯誤 |
| `PROVISION_LOGON_SETTINGS` | `logon-settings` | 以逗號分隔的 `this-pc`、`file-extensions`、`taskbar-thumbnails`；沒有設定或空字串時是全部 |
| `PROVISION_TERMWRAP_ACCEPT_RISK` | `termwrap` | 只有 `yes` 表示知道授權風險並確認；每次套用都要帶入，還原不需要 |
| `PROVISION_RDS_LICENSING_MODE` | `rds-host` | `per-device` 或 `per-user`；要與下一項一起帶入 |
| `PROVISION_RDS_LICENSE_SERVERS` | `rds-host` | 以逗號分隔的主機名稱或 IP |
| `PROVISION_RDS_MULTIPLE_SESSIONS` | `rds-host` | `allow` 或 `deny`：同一使用者能否有多個工作階段 |

`PROVISION_RDS_*` 為空字串時視為沒有帶入，沒有帶入的項目維持機器原本的設定。

### 帳號

`accounts` 建立本機帳號、加入群組與 Remote Desktop Users、開啟遠端桌面，並在所有網路設定檔開放它的連接埠。
沒有提供清單時只建立系統管理員 `bigred`。

指定密碼時用下列寫法，密碼不會出現在命令列；MUST NOT 把密碼寫在指令中。
`accounts.ps1` 的取得方式同[單項取用](#單項取用)：

```powershell
$env:PROVISION_BIGRED_PASSWORD = [Net.NetworkCredential]::new('', (Read-Host -AsSecureString)).Password
powershell.exe -NoProfile -ExecutionPolicy Bypass -File accounts.ps1 apply -Version 0.2.0
Remove-Item Env:PROVISION_BIGRED_PASSWORD
```

帳號名稱含 `.` 或 `-` 時，變數寫成 `${env:PROVISION_<帳號>_PASSWORD}`。

需要其他帳號時以 JSON 陣列提供清單（1 到 50 筆）。設定後只依清單建立，不另外建立 `bigred`：

```powershell
$env:PROVISION_ACCOUNTS = '[{"name":"alice","groups":["S-1-5-32-544"]},{"name":"bob","groups":[]}]'
```

- `name` 是 1 到 20 個英文字母、數字或 `. _ -`，以字母或數字開頭，結尾不是 `.`。
- `groups` 是既有本機群組的名稱或 SID，可以是空陣列。內建群組的名稱隨系統語言改變，建議用 SID（系統管理員是 `S-1-5-32-544`）。
- 清單不放密碼。沒有帶入密碼的新帳號都使用公開的預設值。

密碼的行為：

- 仍是公開預設值時，執行結尾與該帳號每次登入（本機、遠端桌面、SSH 互動登入）都會提醒，改掉後就不再提醒。
  可用遠端桌面登入後按 Ctrl+Alt+End 變更。
- 帳號已存在時，沒有帶入密碼就不改動；帶入時每次都重設。
- 建立的帳號密碼不會到期。帶入的密碼要符合這台機器的密碼規則；停用的既有帳號不自動啟用，以失敗停止。

還原：

- 只刪除由本專案建立的帳號，保留使用者的檔案並印出位置。套用前就有的帳號只移除由本專案加入的群組，重設過的密碼不會改回。
- 要刪除的帳號是目前執行的帳號或仍在登入中（含中斷連線的工作階段與 SSH），或還原後沒有可用的本機管理帳號時，停止且不刪除任何帳號。
- 遠端桌面在套用前是關閉的，還原時會關閉；單獨先還原 `accounts` 時，`termwrap` 或 `rds-host` 也無法再連線。

提醒的限制：

- 判斷不靠反覆登入。改過密碼後，最多以預設值驗證一次；帳號鎖定門檻是 1 到 4 或讀不到時不驗證，
  因此**改回預設值時不會提醒**。
- OpenSSH 的 `DefaultShell` 改成 `cmd.exe` 以外的程式時，SSH 登入不會提醒。

### 登入設定與隱藏關機選項

`logon-settings` 讓每個使用者第一次登入時得到下列設定：

| 識別字 | 設定 |
|---|---|
| `this-pc` | 檔案總管預設開啟「此電腦」 |
| `file-extensions` | 顯示副檔名 |
| `taskbar-thumbnails` | 停用工作列縮圖預覽 |

- 每個使用者的每一項只套用一次，之後自己改掉的內容會保留；之後才建立的帳號也會套用。套用時已登入的使用者，下一次登入才套用。
- 只要其中幾項時設定 `PROVISION_LOGON_SETTINGS`；再次套用時沒有列出的項目會取消註冊。
- 還原只讓之後第一次登入的使用者不再套用，已套用過的使用者不受影響。

`hide-shutdown` 隱藏所有使用者開始功能表與安全性畫面的關機、重新啟動、睡眠與休眠，下一次登入時生效。
不影響登入畫面與指令。Ctrl+Alt+Del 畫面仍有電源圖示，但按下後沒有選項。

### 多人同時使用遠端桌面

兩種做法都預設關閉，以 `-Only` 或整包的 `flags.json` 開啟，還原時也要同樣指定。
實測過的同時連線人數是 Windows 10／11 兩個帳號、Windows Server 三個帳號，超過的人數沒有驗證。

#### Windows 10／11（TermWrap）

> **授權風險：微軟的 Windows 用戶端授權條款不允許多個使用者同時使用同一台電腦。**
> TermWrap 不是微軟支援的功能，使用它不符合授權條款，請自行判斷並承擔風險。

```powershell
$env:PROVISION_TERMWRAP_ACCEPT_RISK = 'yes'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File provision.ps1 apply -Only 'accounts,termwrap' -Version 0.2.0
Remove-Item Env:PROVISION_TERMWRAP_ACCEPT_RISK
```

- 沒有確認風險時不下載、不改動系統，以失敗停止。
- 套用時從上游下載固定版本的 [TermWrap](https://github.com/llccd/TermWrap) v0.7 並比對校驗碼，需要連網；本專案不附它的執行檔。
  它只在記憶體中修改遠端桌面服務，不改寫磁碟上的 `termsrv.dll`。
- 套用與還原會重新啟動遠端桌面服務，經由遠端桌面執行時連線會中斷，工作仍會完成。
- **防毒軟體可能攔截或移除它。** 安裝時發現就回到套用前的狀態；本專案不改動防毒的設定，也不加入排除清單。
  安裝後才被移除時，遠端桌面服務可能無法啟動，要在本機（主控台）執行還原。
- **Windows 更新後可能失效。** 更新後以[狀態檢查](#遠端桌面的狀態檢查)確認「TermWrap 生效」是否仍為「是」。
  失效時可再套用一次；仍不支援時會回到套用前的狀態並回報失敗，要等新的 provision 版本。

#### Windows Server（遠端桌面工作階段主機）

安裝微軟的 `RDS-RD-Server` 角色，不安裝 Connection Broker 等其他角色：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File provision.ps1 apply -Only 'accounts,rds-host' -Version 0.2.0
```

- 安裝與移除角色後要自行重開機才生效。還原只移除由本專案安裝的功能。
- **RDS CAL 由使用者自行取得。** 沒有授權伺服器時只有 120 天寬限期，到期後會拒絕連線；本專案不重設寬限期。
- 授權模式與授權伺服器以 `PROVISION_RDS_LICENSING_MODE`、`PROVISION_RDS_LICENSE_SERVERS` 帶入。
  沒有加入網域的機器用每裝置 CAL；每使用者模式需要 Active Directory。CAL 的版本也有限制，例如 2022 的 CAL 不能用在 Server 2025。

#### 遠端桌面的狀態檢查

`remote-desktop-status.ps1` 只讀取狀態，不改動系統，需要系統管理員權限；取得方式同[單項取用](#單項取用)：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File remote-desktop-status.ps1 -Version 0.2.0
```

每項一行，例如：

```text
遠端桌面服務：執行中
遠端桌面：已開啟
TermWrap 安裝：是
TermWrap 檔案：完整
TermWrap 生效：是
```

Windows Server 以「工作階段主機角色」「授權模式」「授權伺服器」「同一使用者多個工作階段」取代三個 TermWrap 項目。
沒有安裝時結束碼仍是 0；有項目無法確認時是 1。

### Windows 的結束碼

| 結束碼 | 意義 |
|---|---|
| 0 | 成功或略過 |
| 1 | 套用、還原或整批中有項目失敗；沒有系統管理員權限；無法開啟選單 |
| 2 | 用法或版本格式錯誤，或指定的版本與整包不同 |
| 3 | 不支援的系統版本、版次、架構或 PowerShell |
| 4 | 版本不存在、無法得知最新版本、下載失敗、校驗碼不符，或該版沒有這支腳本 |
| 5 | `download` 因舊複本有修改、缺少或多出檔案而停止 |

- 7-Zip 與 IIS Crypto 的下載失敗或校驗碼不符是 1。
- 需要重開機時只以文字說明，不影響結束碼。

### Windows 的限制

| 項目 | 限制 |
|---|---|
| `7zip` | 需要連網下載固定版本。已有其他來源安裝的 7-Zip 時略過，還原也保留它 |
| `system-tweaks` | pagefile 固定為 128 到 512 MB，套用與還原都要重開機才生效。只寫機器層級的設定；已登入 OneDrive 的使用者，側邊欄是否隱藏沒有實測。不支援休眠的機器略過休眠 |
| `tls` | 需要連網下載 IIS Crypto；上游換版時會因校驗碼不符而停止，要等新的 provision 版本。套用與還原都要重開機才生效。會停用 TLS 1.0 與 1.1，只支援它們的程式將無法連線 |
| `ipv6` | 只處理執行當時存在的網卡；之後新增的網卡要再套用一次 |
| `power` | 平衡電源計劃不存在，或還原時原本的計劃已被刪除，都會失敗 |
| `openssh` | 系統沒有內建時由 Windows Update 安裝，需要連網；機器指向 WSUS 時可能無法取得。在所有網路設定檔開放 22 埠。還原由排程工作執行，經由 SSH 還原時連線可能中斷；`%ProgramData%\ssh` 會保留 |
| `windows-update` | 移除 WSUS 伺服器設定，並以政策停用自動更新。網域的群組原則可能重新寫入這些值 |
| `logon-settings` | 每個使用者只套用一次；還原不改已套用過的使用者 |
| `accounts` | 公開的預設密碼與提醒的限制見[帳號](#帳號)；群組原則禁止遠端桌面時停止 |
| `hide-shutdown` | 下一次登入才生效；不影響登入畫面與指令 |
| `termwrap` | 有授權風險；需要連網下載；可能被防毒攔截，或在 Windows 更新後失效 |
| `rds-host` | 需要自行取得 RDS CAL 與重開機 |

## 腳本

現有腳本見[腳本清單](docs/scripts.md)。

新增腳本時依[腳本與驗證腳本的約定](specs/001-access-release-verify/contracts/script-contract.md)撰寫，然後更新索引並檢查：

```sh
uv run python -m tools index
uv run python -m tools check
```

Windows 腳本依[另一份約定](specs/006-windows-system-settings/contracts/scripts.md#撰寫腳本的約定)撰寫。新增腳本或修改 `windows/lib/common.ps1`、`windows/lib/remote-desktop.ps1` 後，先把共用區段寫入腳本，再執行上面兩個指令。
`remote-desktop.ps1` 是第二個共用區段，只寫入有 `# provision:remote-desktop` 標記的腳本：

```sh
uv run python -m tools embed
```

## 維護

指令都從專案根目錄執行。

前置：

- 必要：`uv`、`git`、`bash`、`shellcheck`、`shfmt`、`gh`。
- 實測：Podman、Incus、QEMU（`qemu-system-x86_64`、`qemu-img`）與可讀寫的 `/dev/kvm`、`cloud-localds`、OpenSSH 用戶端（`ssh`、`ssh-keygen`）。遠端桌面登入的案例另需 `xfreerdp3`（套件 `freerdp3-x11`）、`Xvfb`、`xdotool`。
- Windows 實測：上列的 QEMU、`/dev/kvm` 與 OpenSSH 用戶端，另需 `genisoimage`；Windows 11 再加上 `swtpm` 與帶 Secure Boot 的 OVMF（套件 `ovmf`）。

| 指令 | 用途 |
|---|---|
| `uv run python -m tools doctor` | 檢查開發環境，不安裝任何東西；缺少實測工具時只提示，不影響結束碼 |
| `uv run python -m tools check` | 離線檢查，含 Windows 腳本的結構；不檢查 PowerShell 語法 |
| `uv run python -m tools embed` | 把 `windows/lib/` 的共用區段寫入 Windows 腳本 |
| `uv run python -m tools windows-syntax` | 以 Windows PowerShell 5.1 檢查全部 `.ps1` 的語法；只能在 Windows 執行 |
| `uv run python -m tools selftest` | 驗證工具的自我檢查，不使用網路、容器或 VM |
| `uv run python -m tools test <環境> [--script <路徑>]... [--timeout <秒>]` | 一層 Linux 實測 |
| `uv run python -m tools windows-image measure <ISO>` | 印出 ISO 的大小與 SHA-256 |
| `uv run python -m tools windows-image build <系統> --iso <ISO>` | 無人安裝並建立 Windows 實測的底層 |
| `uv run python -m tools windows-image remove <系統>` | 刪除該系統的底層，不刪除 ISO |
| `uv run python -m tools test windows-vm [--script <路徑>]... [--platform <系統>]... [--timeout <秒>]` | Windows 實測 |
| `uv run python -m tools verify [--timeout <秒>]` | 依序執行 `check`、`selftest`、三層 Linux 實測與 `test windows-vm`，任一步失敗就中止 |
| `uv run python -m tools index` | 產生索引與腳本清單 |
| `uv run python -m tools affected` | 列出相對於上一版受影響的腳本 |
| `uv run python -m tools release <版本> [--breaking <說明>]... [--dry-run]` | 核對並發佈 |

結束碼：0 為成功，1 為檢查、實測或核對未通過，2 為用法錯誤。

- 下列的環境、時限與案例定義只適用 Linux；Windows 見 [Windows 的實測](#windows-的實測)。
- `<環境>` 是 `container`、`system-container` 或 `vm`。
- `--script` 的路徑例如 `ubuntu/demo-base.sh`；沒有指定時測全部腳本。
- `--timeout` 是每支腳本在每個系統版本的總時限（含建立環境），預設容器 600 秒、系統容器 900 秒、VM 1800 秒；有案例定義的腳本則是每個案例的時限。
- 案例定義放在 `cases/linux/<發行版>/`：`<名稱>.json` 與選用的前置腳本 `<名稱>.setup.sh`，格式見[實測案例](specs/002-linux-system-settings/contracts/test-cases.md)。不會發佈。
- 實測結果寫入 `records/`。紀錄只由 `test`（含 `verify`）產生，MUST NOT 手動建立或修改。

單元測試：

```sh
uv run python -m unittest discover -s tests -t .
```

需要 PowerShell 5.1 的測試在 Linux 會略過。推送後由 GitHub Actions 的 `windows` 工作執行它們與 `windows-syntax`。

### Windows 的實測

安裝 `swtpm` 或下載 Windows 映像之前，MUST 先完成[前置並取得管理者同意](specs/006-windows-system-settings/quickstart.md#3-實機驗證的前置需要管理者先完成)。

1. 自行登記並下載微軟評估版 ISO；工具沒有下載功能。量測後把大小與 SHA-256 填入 `tools/windows-platforms.json`，沒有 SHA-256 時 `build` 會拒絕：

   ```sh
   uv run python -m tools windows-image measure <ISO 的路徑>
   ```

2. 建立底層，再測一支腳本確認流程可用：

   ```sh
   uv run python -m tools windows-image build windows-server-2025 --iso <ISO 的路徑>
   uv run python -m tools test windows-vm --script windows/power.ps1 --platform windows-server-2025
   ```

- `<系統>` 是 `windows-server-2022`、`windows-server-2025`、`windows-10-22h2` 或 `windows-11-24h2`。沒有 `--platform` 時測全部系統。
- 底層放在 `~/.cache/provision/windows/<系統>/`（有設定 `XDG_CACHE_HOME` 時依它）。建立時至少需要 40 GiB 的可用空間；Server 需要連網啟用。
- 底層超過評估天數後不能使用，要先 `remove` 再重新 `build`。空間不足時可一次只保留一個系統。
- `--timeout` 是每個案例的總時限，預設 7200 秒；`build` 的總時限是 4 小時。Windows 11 的 `openssh` 每次安裝元件約 15 分鐘，全部案例約 3 小時。
- 案例定義放在 `cases/windows/`：`<名稱>.json` 與選用的 `<名稱>.<案例>.setup.ps1`、`<名稱>.<案例>.change.ps1`，格式見 [Windows 的實測案例](specs/006-windows-system-settings/contracts/test-cases.md)。不會發佈。
- 多步驟（重開機、遠端桌面與 SSH 登入）的案例用 `steps` 流程，另用 `<名稱>.<案例>.<步驟>.ps1`，格式見 [`steps` 案例](specs/007-windows-accounts-rdp/contracts/test-cases.md)。含遠端桌面連線的案例需要 `xfreerdp3` 與 `Xvfb`。
- 沒有底層或缺少工具時，`test windows-vm` 的結果是失敗，`verify` 也會停在這一步。

## 發佈步驟

> 在 Windows 腳本取得四個系統的通過紀錄之前，`release` 會拒絕任何含 `windows/` 的發佈，包含只改 Linux 的版本。

1. 修改腳本。新增、移除腳本或改了檔頭時，執行 `uv run python -m tools index`；改了 `windows/lib/` 的檔案時，執行 `uv run python -m tools embed`。
2. 離線檢查（PowerShell 語法在推送後由 GitHub Actions 檢查）：

   ```sh
   uv run python -m tools check
   ```

3. 實測受影響的腳本：
   - 有改動的腳本，以及直接或間接串接它的腳本。
   - 改到 `run.sh` 或 `lib/common.sh` 時是全部腳本；改到其他 `lib/` 檔案時，是載入它的腳本，以及直接或間接串接那些腳本的腳本。
   - 改到案例定義或前置腳本時，是該案例的腳本。
   - Windows：改到任一設定項目的腳本、`flags.json` 或 `menu.json` 時，也包含 `windows/provision.ps1` 與 `windows/menu.ps1`；改到 `windows/provision.ps1` 時也包含 `windows/menu.ps1`；改到 `windows/lib/common.ps1` 時是全部 Windows 腳本；改到 `windows/lib/remote-desktop.ps1` 時是內嵌它的腳本，以及依前述規則受影響的入口。

   執行 `verify` 測全部，或用 `test` 逐層測指定腳本；腳本宣告的每種環境都要通過，Windows 腳本則是四個系統都要通過：

   ```sh
   uv run python -m tools verify
   uv run python -m tools test container --script ubuntu/demo-chain.sh
   uv run python -m tools test windows-vm --script windows/power.ps1
   ```

4. commit `records/` 的紀錄。
5. 合併到 `main`。工作目錄要乾淨，且 `HEAD` 等於 `origin/main`。推送後等 `HEAD` 的 `check` 與 `windows` 兩個 GitHub Actions 工作都成功，否則 `release` 會拒絕。
6. 列出受影響的腳本，並只做核對：

   ```sh
   uv run python -m tools affected
   uv run python -m tools release 0.2.0 --dry-run
   ```

7. 發佈（以 `gh` 建立 Release 並標為最新）：

   ```sh
   uv run python -m tools release 0.2.0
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
