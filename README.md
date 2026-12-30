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

## 容器與 Kubernetes

下列指令以 root 執行。腳本不接受參數；Alpine 把路徑的 `ubuntu/` 改為 `alpine/`。
個別腳本與可否供映像建置使用，見[腳本清單](docs/scripts.md)。

### 容器引擎

```sh
sh run.sh -v 0.1.0 ubuntu/docker.sh
sh run.sh -v 0.1.0 ubuntu/podman.sh
```

- `docker.sh` 安裝 Docker 與 Compose（Ubuntu 另含 buildx），啟動服務並設為開機啟動。
- `podman.sh` 安裝 Podman、skopeo、buildah 與 catatonit，並設定核心模組與資源上限。它也會停用 swap 與 IPv6。
- 先裝 Docker 再裝 Podman 時，若出現 `注意：`，重開機後 Podman 的容器才能連到外部。

### Kubernetes 節點

```sh
sh run.sh -v 0.1.0 ubuntu/kubernetes.sh
```

- 只準備節點：安裝 CRI-O、kubeadm、kubelet、kubectl 與 etcd 客戶端並完成設定。
- **不建立叢集，也不加入叢集。** 完成後自行執行 `kubeadm init` 或 `kubeadm join`；在那之前 kubelet 反覆重新啟動屬於正常。
- 會停用 swap 與 IPv6。
- 原有單獨安裝的 `/usr/local/bin/kubectl` 會移除，改用節點套件的 kubectl。

#### 指定節點次版本

環境變數 `PROVISION_KUBERNETES_VERSION`，只用於 `kubernetes.sh`。以一般使用者執行時，先 `export` 再用 `--preserve-env` 傳入：

```sh
export PROVISION_KUBERNETES_VERSION=1.36
sudo --preserve-env=PROVISION_KUBERNETES_VERSION sh run.sh -v 0.1.0 ubuntu/kubernetes.sh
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
sh run.sh -v 0.1.0 ubuntu/k8s-tools.sh
sh run.sh -v 0.1.0 ubuntu/kubectl.sh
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
sh run.sh -v 0.1.0 ubuntu/nodejs.sh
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
sh run.sh -v 0.1.0 ubuntu/lxqt.sh
sh run.sh -v 0.1.0 ubuntu/xfce.sh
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
sudo --preserve-env=PROVISION_RDP_PASSWORD sh run.sh -v 0.1.0 ubuntu/lxqt.sh
```

已在 root shell 時，第一行相同，第二行不需要 `sudo`。MUST NOT 把密碼寫在 `sudo` 後面。

### 桌面軟體

```sh
sh run.sh -v 0.1.0 ubuntu/chrome.sh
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
ADD https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh /tmp/run.sh
RUN sh /tmp/run.sh -v 0.1.0 ubuntu/lxqt.sh && rm /tmp/run.sh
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
- 實測：Podman、Incus、QEMU（`qemu-system-x86_64`、`qemu-img`）與可讀寫的 `/dev/kvm`、`cloud-localds`、OpenSSH 用戶端（`ssh`、`ssh-keygen`）。遠端桌面登入的案例另需 `xfreerdp3`（套件 `freerdp3-x11`）、`Xvfb`、`xdotool`。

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
