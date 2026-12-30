# Data Model: Linux 容器與 Kubernetes 工具

沒有資料庫；全部是目標機器上的檔案與 repo 內的檔案。決定的理由見 [research.md](./research.md)。
執行環境的判斷沿用 [002 的 data-model](../002-linux-system-settings/data-model.md#執行環境)，這裡只寫增加的部分。

## 各環境的步驟

「略過」都 MUST 印出原因。

| 步驟 | `none` | `system-container` | `vm`、`physical` |
|---|---|---|---|
| 安裝軟體、寫入設定檔 | 做 | 做 | 做 |
| 啟動服務、設為開機啟動 | 略過 | 做 | 做 |
| 網路參數（由 `network` 處理） | 只寫檔 | 做 | 做 |
| 停用 swap（由 `swap-off` 處理） | 略過 | 略過 | 做 |
| 載入核心模組、把 `/` 設為 shared（只有 Alpine） | 只寫檔 | 只寫檔 | 做 |
| 套用資源上限 | 只寫檔 | 只寫檔 | 做 |
| 建立 `kind` 容器網路 | 略過 | 有 podman 時做 | 有 podman 時做 |

## 帶入的值

| 環境變數 | 預設值 | 規則 |
|---|---|---|
| `PROVISION_KUBERNETES_VERSION` | 沒有指定 | 次版本，符合 `^1\.(0\|[1-9][0-9]*)$`，例如 `1.37`；只由 `kubernetes.sh` 讀取。空字串視為沒有指定 |
| `PROVISION_WAIT_TIMEOUT` | `600` | 沿用 002 |

其他工具沒有版本變數。值不合規則時，MUST 在改動系統前停止。

## Kubernetes 節點

| 欄位 | 來源 |
|---|---|
| 預設次版本 | `lib/kubernetes.sh` 的一個常數，值為 `1.37`；兩個發行版共用 |
| 節點套件 | Ubuntu：`kubeadm`、`kubelet`、`kubectl`、`cri-o`、`cri-tools`；Alpine 同名 |
| 目前的次版本 | 已安裝的 `kubeadm`、`kubelet`、`kubectl`、`cri-o` 的套件版本，只取前兩段 |

`cri-tools` 的次版本不列入比對：Alpine 3.25 提供的是 1.36，與 Kubernetes 1.37 搭配可用（實測）。

目標次版本是帶入的值，沒有帶入時是預設值。先決定動作，之後才改動系統：

| 已安裝的節點套件 | 沒有指定版本 | 明確指定版本 |
|---|---|---|
| 沒有 | 安裝預設的次版本 | 安裝指定的次版本 |
| 全部是目標次版本 | 略過套件，不更動修補版本 | 同左 |
| 都是目標次版本，但不齊全 | 只補上缺少的套件 | 同左 |
| 有任何一個是別的次版本 | 停止，說明目前與預設的版本 | 更換成指定的版本，可升可降 |

- 安裝或更換前，MUST 先確認 Kubernetes 與 CRI-O 都有目標次版本；缺少任何一個就停止，節點與套件來源不變。
- 略過套件時，仍 MUST 補齊並讀回設定檔、服務與補全。
- 完成後 MUST 讀回：`kubeadm`、`kubelet`、`kubectl`、`crio` 的次版本都等於目標。

### 套件來源（只有 Ubuntu）

| 來源 | 網址（`<次版本>` 例如 `1.37`） | 主金鑰指紋 |
|---|---|---|
| Kubernetes | `https://pkgs.k8s.io/core:/stable:/v<次版本>/deb/` | `DE15B14486CD377B9E876E1A234654DA9A296436` |
| CRI-O | `https://download.opensuse.org/repositories/isv:/cri-o:/stable:/v<次版本>/deb/` | `85B67D5C50100B1AC8CEFE49CBA9C85640A2B579` |

金鑰檔 MUST 剛好含一把主金鑰，且指紋與上表相同，才可放入系統。

## 固定版本的工具

唯一的定義在 `lib/tools.sh`。校驗碼是 2026-12-30 下載後量測的 SHA-256；「上游」欄說明是否與上游公布的值相同。

| 工具 | 版本 | 下載網址 | SHA-256 | 上游 |
|---|---|---|---|---|
| kind | 0.33.0 | `https://github.com/kubernetes-sigs/kind/releases/download/v0.33.0/kind-linux-amd64` | `aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d` | 與 GitHub 列出的 digest 相同 |
| kubectl | 1.37.4 | `https://dl.k8s.io/release/v1.37.4/bin/linux/amd64/kubectl` | `dbb78632a3ce9f64c5dbe98bf4200d3063ef67f806745cdf95caf0e1497f4ca8` | 與 `.sha256` 相同 |
| krew | 0.5.0 | `https://github.com/kubernetes-sigs/krew/releases/download/v0.5.0/krew-linux_amd64.tar.gz` | `5d5a221fffdf331d1c5c68d9917530ecd102e0def5b5a6d62eeed1c404efb28a` | 與 `.sha256` 相同 |
| kustomize | 5.8.3 | `https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2Fv5.8.3/kustomize_v5.8.3_linux_amd64.tar.gz` | `cb9e31198d3f63b44848bd0afc4c8efc56e6cfef9c93a4a39a211940e6decd61` | 與 `checksums.txt` 相同 |
| kube-linter | 0.8.3 | `https://github.com/stackrox/kube-linter/releases/download/v0.8.3/kube-linter-linux.tar.gz` | `1a6d8419b11971372971fdbc22682b684ebfb7cf1c39591662d1b6ca736c41df` | 沒有校驗碼檔；與 GitHub 列出的 digest 相同 |
| helm | 4.3.3 | `https://get.helm.sh/helm-v4.3.3-linux-amd64.tar.gz` | `6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656` | 與 `.sha256sum` 相同 |
| hadolint | 2.19.0 | `https://github.com/hadolint/hadolint/releases/download/v2.19.0/hadolint-linux-x86_64` | `be87c92c3ffa61ebaaa241784b133250fdc024f3c15c3b86a02137d967af599c` | 與 `checksums.sha256` 相同 |
| virtctl | 1.10.0 | `https://github.com/kubevirt/kubevirt/releases/download/v1.10.0/virtctl-v1.10.0-linux-amd64` | `a46a344917e7131c5bdebcc186804b16127b9b6606525e39beacfbb9e326e737` | 沒有校驗碼檔，使用自行量測的值；與 GitHub 列出的 digest 相同 |
| vcluster | 0.38.1 | `https://github.com/loft-sh/vcluster/releases/download/v0.38.1/vcluster-linux-amd64` | `11d99017c97bf84afa276c36a6ae7c74a11ee94c93ba2f40993248a24bf50ac3` | 與 `checksums.txt` 相同 |

- 安裝位置是 `/usr/local/bin/<工具>`；krew 例外，在每個使用者的 `~/.krew`。
- kubectl 的次版本 MUST 等於節點的預設次版本，由單元測試檢查。

### 工具的狀態

```text
沒有 ───────── 下載、比對、安裝 ─────→ 目標版本 ── 重跑 ─→ 略過
別的版本 ───── 下載、比對、取代 ─────→ 目標版本（輸出寫明原本的版本，沒有備份）
任何狀態 ───── 下載失敗或校驗碼不符 ─→ 維持原狀，回報失敗
```

無法執行或讀不出版本的既有檔案視為別的版本，原本的版本寫「無法判斷」。

### kubectl 的來源

| 主機狀態 | `kubectl.sh`、`k8s-tools.sh` | `kubernetes.sh` |
|---|---|---|
| 有 `kubectl` 套件 | 略過並寫明現有版本；MUST NOT 寫入 `/usr/local/bin/kubectl` | 使用套件；`/usr/local/bin/kubectl` 存在時移除並說明 |
| 只有單獨安裝的 | 依上面的狀態處理 | 節點套件安裝成功後移除單獨安裝的那一份並說明 |

## 目標機器上的檔案

| 檔案 | 由誰寫入 | 用途 |
|---|---|---|
| `/etc/modules-load.d/provision-containers.conf` | `podman`、`kubernetes` | 開機載入 `br_netfilter`、`overlay`、`nf_conntrack`、`fuse` |
| `/etc/sysctl.d/zz-provision-containers.conf` | `podman`、`kubernetes` | 資源上限與 bridge 的過濾，見下表 |
| `/etc/init.d/provision-rshared` | `podman`、`kubernetes`（Alpine） | 開機時把 `/` 設為 shared 掛載 |
| `/etc/apt/keyrings/provision-kubernetes.asc`、`provision-cri-o.asc` | `kubernetes`（Ubuntu） | 比對過指紋的簽章金鑰 |
| `/etc/apt/sources.list.d/provision-kubernetes.list`、`provision-cri-o.list` | `kubernetes`（Ubuntu） | 上游套件來源，以 `signed-by` 限定金鑰 |
| `/etc/crio/crio.conf.d/20-provision.conf` | `kubernetes` | CRI-O 設定，內容見 [research.md](./research.md) R7 |
| `/etc/crictl.yaml` | `kubernetes` | crictl 連到 `unix:///run/crio/crio.sock` |
| `/usr/local/share/bash-completion/completions/kubectl` | `kubectl`、`kubernetes` | bash 補全 |
| `/etc/profile.d/provision-krew.sh` | `krew` | 把 `~/.krew/bin` 加入 `PATH`；MUST 是 ash、dash 與 Bash 都能執行的寫法 |
| `~/.krew/` | `krew` | 每個使用者自己的 krew，擁有者是該使用者 |
| `/etc/cni/net.d/kind.conflist`（22.04）或 podman 的網路設定 | `kind` | 名為 `kind` 的容器網路 |

共用的檔案由同一個函式寫入，內容相同，所以兩支腳本先後執行不會互相改動。

### 資源上限與核心參數

| 參數 | 值 |
|---|---|
| `fs.inotify.max_user_watches` | 1048576 |
| `fs.inotify.max_user_instances` | 512 |
| `net.netfilter.nf_conntrack_max` | 524288 |
| `net.bridge.bridge-nf-call-iptables` | 1 |

IPv4 轉送由 `network.sh` 設定，不重複寫入。

## 實測案例（擴充 002）

案例增加一個選填欄位 `nesting`，見 [contracts/test-cases.md](./contracts/test-cases.md)。案例檔的其他欄位、內容指紋與紀錄格式都不變。
