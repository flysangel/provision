# Research: Linux 容器與 Kubernetes 工具

**Date**: 2026-12-30 | **Spec**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md)

標「實測」的內容是 2026-12-30 在維護者的機器上，以 001 釘住的映像啟動用完即丟的 VM、系統容器或容器得到的結果。
標「查證」的內容是同一天讀取上游套件庫或發佈頁的結果。標「舊腳本」的內容來自舊 `provision` repo 的 `package/`。
標「待確認」的內容沒有依據，實作時 MUST 先確認。

## plan-input 逐項對照

執行 plan 前已逐項與 constitution v1.1.0、spec 及其他 [constraint] 項目比對，沒有發現衝突。

| # | 項目 | 比對結果 | 如何遵守或考量 |
|---|---|---|---|
| 1 | [constraint] 預設 Kubernetes 次版本要同時存在於 Alpine 穩定版套件庫與 Ubuntu 的上游套件庫，且兩邊都有相同次版本的 CRI-O | 與 FR-004、FR-005 一致 | 預設為 1.37。查證：Alpine 3.25 community 有 Kubernetes 1.37.4 與 CRI-O 1.37.4；Ubuntu 的上游套件庫有 1.37.4 與 1.37.5（R3） |
| 2 | [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對 | 與原則 IX 一致 | 使用的第三方套件庫只有 Kubernetes 與 CRI-O 兩個；放入系統前比對主金鑰的完整指紋（R4） |
| 3 | [constraint] 附帶設定檔（例如 CRI-O 的設定）內嵌在 .sh 腳本，不改變 001 發佈檔案的範圍 | 與原則 X、001 的 data-model 一致 | CRI-O、crictl、核心模組、資源上限、OpenRC 服務與 krew 的 manifest 都是 `.sh` 內的 here-document；新增的函式檔屬於既有的 `lib/`（R2、R7） |
| 4 | [constraint] 實測沿用 002 的多案例功能，不另外建立一套 | 與 002 的 FR-027 一致 | 全部使用 `cases/linux/` 的案例；只替既有格式增加一個選填欄位 `nesting`，流程、判定、指紋與紀錄都不變（R10） |
| 5 | [constraint] 維護工具只用 Python 標準函式庫 | 與原則 X 一致 | `tools/` 只增加 `nesting` 的讀取與傳遞；`pyproject.toml` 仍沒有依賴 |
| 6 | [not-a-constraint] 2026-12-30 查證：Alpine 3.25 community 與 Ubuntu 的上游套件庫都有 Kubernetes 1.37 與 CRI-O 1.37 | 與項目 1 一致 | 採納，並重新查證屬實。Kubernetes 1.38.0 已發佈，但 CRI-O 的上游套件庫還沒有 1.38，Alpine 3.25 也沒有，所以不用最新版（R3） |
| 7 | [not-a-constraint] 舊的 images 取用 Ubuntu 的 Docker、Podman、kubectl、整組工具，以及 Alpine 的 Podman、整組工具；這些腳本要標示供映像建置使用 | 與 US1-3、US3-10 一致 | 採納。兩個發行版的 `docker`、`podman`、`kubectl`、`k8s-tools` 都標示；Alpine 的 `docker` 與 `kubectl` 舊的 images 沒有取用，但 US1-3 與 US3-10 沒有區分發行版 |
| 8 | [not-a-constraint] 系統容器內能否執行 Docker 與 Podman 的容器，取決於實測環境是否允許巢狀容器，待實測確認 | 與 US1-4 一致 | 已實測：不允許巢狀時四個系統都不能執行；允許巢狀時也不是全部能執行。所以系統容器只驗證軟體、設定檔與服務，執行容器在 VM 驗證（R10） |

## R1. 腳本的切分與名稱

- **Decision**: 每個發行版 13 支，名稱與宣告見 [contracts/scripts.md](./contracts/scripts.md)。與舊名稱的對照：`k8s` 為 `kubernetes`、`k8stools` 為 `k8s-tools`、
  `kubelinter` 為 `kube-linter`、`kubevirt` 為 `virtctl`；`docker`、`podman`、`kind`、`kubectl`、`krew`、`kustomize`、`helm`、`hadolint`、`vcluster` 不變。
  全部宣告三種環境。
- **Rationale**: 改名的四支改用工具本身或用途的名稱，001 的檔名規則允許連字號。每支在三種環境都有步驟要做，依 002 的約定，不宣告就代表全部步驟都會略過。
- **Alternatives considered**: 一支腳本以參數選工具（串接與指紋只認得腳本路徑，參數也違反 002 的約定）。

## R2. 共用函式的位置

- **Decision**: 新增四個函式檔，不修改 `run.sh` 與既有的 `lib/`：

  | 檔案 | 提供 | 載入它的腳本 |
  |---|---|---|
  | `lib/container.sh` | 核心模組、資源上限、Alpine 的 shared 掛載 | `podman`、`kubernetes` |
  | `lib/kubernetes.sh` | 預設次版本、版本判斷、金鑰比對、CRI-O 與 crictl 設定 | `kubernetes` |
  | `lib/kubectl.sh` | 判斷節點套件的 kubectl、產生補全 | `kubectl`、`kubernetes` |
  | `lib/tools.sh` | 固定版本的表、下載比對與取代、krew 的安裝 | 九個工具 |

  `PROVISION_KUBERNETES_VERSION` 的檢查寫在 `lib/kubernetes.sh`，不放進 `lib/system.sh` 的 `provision_value`。
- **Rationale**: 改 `lib/system.sh` 會讓 002 的 25 支腳本紀錄全部失效。kubectl 的共用部分獨立一檔，改工具版本才不會讓節點腳本也要重測。
  兩個發行版載入同一張表，才符合 FR-011「只在一處定版本」。
- **已知代價**: 改任何一個工具的版本，都要重測兩個發行版的全部工具腳本。
- **Alternatives considered**: 每個工具一個函式檔（九個小檔，下載與取代的程式仍要共用，但函式檔不得互相載入）。

## R3. 預設的 Kubernetes 次版本（spec 留給 plan）

- **Decision**: 預設 1.37。以 `PROVISION_KUBERNETES_VERSION` 指定別的次版本，只接受 `1.37` 這種寫法。
- **Rationale**: 查證結果如下，1.37 是兩邊都有相同次版本 CRI-O 的最新版。

  | 次版本 | Alpine 3.25 | Ubuntu：Kubernetes | Ubuntu：CRI-O |
  |---|---|---|---|
  | 1.36 | 沒有 | 1.36.8 | 1.36.10 |
  | 1.37 | 兩者都是 1.37.4 | 1.37.4 | 1.37.5 |
  | 1.38 | 沒有 | 1.38.0 | 沒有（404） |

  實測：以 1.37 在四個系統的 VM 準備節點後，`kubeadm init` 都成功；重開機後 CRI-O 執行中，控制平面的容器也會啟動。
  Alpine 的第一次嘗試沒有設定 shared 掛載、也先啟動了 kubelet，`kubeadm init` 等不到 API 伺服器而失敗；
  改用 R7 的設定並重開機後成功。沒有分別測出是哪一項造成。
- **環境變數而不是參數**: 沿用 002 的約定，有任何參數就停止。
- **Alternatives considered**: 執行時查詢最新版（舊腳本的做法；違反 FR-004，且今天會因為沒有 CRI-O 1.38 而失敗）。

## R4. 第三方套件庫與簽章金鑰（spec 留給 plan）

- **Decision**: 只有 Ubuntu 的 `kubernetes` 使用第三方套件庫，網址與指紋見 [data-model.md](./data-model.md#套件來源只有-ubuntu)。流程：
  1. 確認兩個套件庫都有目標次版本；沒有就停止，不更動來源。
  2. 下載 `Release.key` 到暫存目錄，以 `gpg --show-keys --with-colons` 讀出指紋；MUST 剛好一把主金鑰且等於固定的值。
  3. 放入 `/etc/apt/keyrings/`，來源以 `signed-by` 限定，只信任該來源。
  4. 更新清單失敗時，還原原本的來源與金鑰。
- **Rationale**: 比對指紋而不是檔案的校驗碼，因為上游延長期限時檔案會變、指紋不變。查證：兩個套件庫的金鑰在不同次版本都相同，
  與 `build.opensuse.org` 專案的名稱相符。`gpg` 套件三個 Ubuntu 版本都有，由腳本安裝；`gpgv` 不能列出指紋。
- **已知風險**: CRI-O 的金鑰目前到 2027-04-22 為止，Kubernetes 的到 2029-02-22。上游通常延長期限，所以每次安裝或更換都重新下載金鑰；
  上游換成新的金鑰時會停止，要由維護者確認後改指紋。
- **不使用** `pkgs.k8s.io/addons:/cri-o:`：查證時回應 403；舊腳本也記載上游已遷移。
- **Alternatives considered**: 把金鑰內容內嵌在腳本（期限延長後就要重新發佈，指紋已足以確認身分）。

## R5. Docker

- **Decision**: 兩個發行版都用自己的套件庫。Ubuntu：`docker.io`、`docker-compose-v2`、`docker-buildx`；Alpine：`docker`、`docker-cli-compose`。
- **Rationale**: 查證：Ubuntu 三個版本都有 Engine 29.1.3、Compose 2.40.3 與 buildx 0.30.1，由 Ubuntu 的簽章保證，不必多信任一個套件庫。
  實測：四個 VM 都能執行容器與 Compose，重開機後服務仍在執行。
- Alpine 的 `docker` 會一併裝入 buildx（實測），spec 只要求 Ubuntu 有，所以不驗證也不移除。
- **Alternatives considered**: Docker 官方套件庫（舊腳本的做法；版本較新，但多一把金鑰與一個來源要維護，spec 沒有需要它的功能）。

## R6. Podman 與資源上限（spec 留給 plan）

- **Decision**:
  - 先串接 `swap-off` 與 `network`，再安裝套件、寫入核心模組與資源上限。
  - 套件：共同為 `podman`、`skopeo`、`buildah`、`catatonit`。Alpine 另加 `nftables`；Ubuntu 24.04 起另加 `netavark`、`aardvark-dns`、`nftables`；
    22.04 沒有這些套件，另加 `containernetworking-plugins` 與 `golang-github-containernetworking-plugin-dnsname`。
  - Alpine 啟用 `cgroups` 服務，並以自己的 OpenRC 服務在開機時把 `/` 設為 shared 掛載。
  - 核心模組與上限的值見 [data-model.md](./data-model.md#資源上限與核心參數)。
- **Rationale**:
  - 實測：Alpine 與 26.04 沒有 `nft` 命令時，netavark 不能啟動容器。加上上述套件後，四個 VM 都能執行容器、連到外部，並以名稱互相解析。
  - 上限沿用舊腳本的 `max_user_instances` 512 與 `nf_conntrack_max` 524288。`max_user_watches` 由 524288 改為 1048576：核心依記憶體自動計算預設值，
    而計算的上限就是這個值（查證 Linux 6.8 的 `inotify_user.c`），所以不會調低大記憶體主機原本的值。實測：2 GB 的 VM 預設約 15000 到 17000，instances 為 128。
  - 不沿用 `ip_tables`、`ip_conntrack` 模組：後者是 `nf_conntrack` 的舊名；舊腳本記載 Alpine 的核心已沒有獨立的 `ip_tables`。
    其他四個模組在四個 VM 都能載入，重開機後仍在，資源上限也都生效（實測）。
  - 實測：系統容器內這些 `fs.*` 參數不可寫入，由主機決定；所以只寫檔，套用標明「略過」。
- **與 Docker 並存**: 實測：主機原本沒有開啟 IPv4 轉送時，Docker 會把 `FORWARD` 的預設改為丟棄，Alpine 與 26.04 的 Podman 容器因此連不到外部。
  先開啟轉送再啟動 Docker 就正常。`podman.sh` 會先執行 `network`，所以先 Podman 後 Docker 沒有問題；
  先 Docker 後 Podman 時，`podman.sh` 偵測到這個狀態就提示重開機，不自行改防火牆。
  - 實測（T009，2026-12-30）：四個系統的 VM 先關閉轉送並安裝 Docker，再執行 `podman.sh`，都會印出 `注意：`。
    26.04 在重開機前，Podman 的容器連不到外部；重開機後 `FORWARD` 的預設恢復為接受。四個系統重開機後，容器都能連到外部，也能以名稱互相解析。
  - 實測（T009，2026-12-30）：26.04 以完整套件加上 Docker，重開機後在名為 `kind` 的網路連續 12 次建立一對容器並互相解析，12 次都成功，
    清除容器也沒有錯誤訊息；期間也以 Docker 執行容器。
  - 已有 Docker 時，`podman` 的執行環境相依由 `runc` 滿足而不裝 `crun`。實測四個系統都能以 `runc` 執行容器，所以 `podman` 不另外安裝 `crun`。
- **Alternatives considered**: 使用建議套件（會多裝不需要的套件，且各版本不同）；安裝 Docker 時直接改防火牆規則（影響主機的安全設定）。

## R7. Kubernetes 節點

- **套件 Decision**: Ubuntu 為 `kubeadm`、`kubelet`、`kubectl`、`cri-o`、`cri-tools`、`etcd-client`、`conntrack`；
  Alpine 為 `kubeadm`、`kubelet`、`kubectl`、`cri-o`、`cri-tools`、`crun`、`etcd-ctl`、`conntrack-tools`。
  - Ubuntu 以完整版本字串安裝，前五個套件設為 hold；更換時用 `--allow-change-held-packages --allow-downgrades`，完成後重新 hold。
  - Alpine 以 `kubeadm~1.37` 這種寫法安裝，`/etc/apk/world` 會記下次版本，一般升級不會跨次版本。
  - Alpine 的套件庫清單含有 edge，且 edge 有目標次版本的另一個版本時，在改動前停止（T013）。
    理由：`~1.37` 的寫法不能限定來源，`apk` 會選較新的 edge 版本，違反 FR-004 只用穩定版套件庫。
  - 理由：沒有 hold 時，一般的套件更新就會更動運作中節點的版本。實測：1.36 升到 1.37 再降回 1.36 都成功；
    Alpine 指定 `~1.36` 時安裝失敗、不更動系統，而可用版本可由 `apk policy` 取得。
  - 實測：Alpine 已有 Docker 時，`cri-o` 的執行環境相依由 `runc` 滿足，不會裝 `crun`，CRI-O 因此無法啟動；所以明確安裝 `crun`。
- **CRI-O 設定 Decision**: 寫在 `/etc/crio/crio.conf.d/20-provision.conf`，不更動套件的檔案。
  - `conmon_cgroup = "pod"`；`cgroup_manager` 在 Ubuntu 為 `systemd`，Alpine 為 `cgroupfs`；`default_runtime = "crun"`。
  - `plugin_dirs` 為 `/opt/cni/bin/` 與 `/usr/libexec/cni/`，因為叢集網路元件放在前者，Alpine 的套件放在後者。
  - `default_capabilities` 是 CRI-O 的預設再加上 `SETFCAP`、`AUDIT_WRITE`、`SYS_CHROOT`、`NET_RAW`。
    沿用舊腳本：容器內的 SSH、sudo 與 ping 需要它們。代價是全部容器的預設權限較大。
  - 不設定 `pause_image`：實測 CRI-O 1.37 預設的 `registry.k8s.io/pause:3.10.2` 可正常使用。舊腳本另外修補，是因為設定檔會整份取代。
  - 不寫 `runtime_path`：Ubuntu 的套件把 `crun` 放在 `/usr/libexec/crio/`，並已在 `10-crio.conf` 設定；舊腳本寫的 `/usr/bin/crun` 不存在。
- **服務 Decision**: 啟用並啟動 `crio`，讀回執行中且 `crictl version` 連得到。`kubelet` 只設為開機啟動，不要求執行中。
  - Alpine 的 `/` 預設不是 shared 掛載，沿用 R6 的 OpenRC 服務，排在 `crio` 與 `kubelet` 之前。實測重開機後有效。
  - 更換套件後的重新啟動（T012 實測，2026-12-30，Ubuntu 24.04，1.36 換成 1.37）：`cri-o` 的套件會自動重新啟動執行中的 `crio`；
    `kubelet` 的套件只重新載入 systemd 的設定，不重新啟動服務。所以 `kubernetes.sh` 在更換後自己重新啟動兩者；
    執行中的程式檔已被取代時也會重新啟動，中斷後重跑才能接續。
  - 實測：Alpine 的 kubelet 在加入叢集前重試數次後停止；之後 `kubeadm init` 仍會啟動它。所以不改重試設定。
  - 不建立 `/etc/machine-id`：舊腳本說明 CRI-O 需要它，但實測 Alpine 沒有這個檔案時 CRI-O 與 `kubeadm init` 都正常。
- **etcd 客戶端**: 版本跟隨各套件庫（22.04 為 3.3、24.04 為 3.4、26.04 為 3.5、Alpine 為 3.7）。FR-011 的固定版本不含節點套件，FR-003 只要求可執行。
  實測：22.04 的 `etcdctl` 預設使用第 2 版 API，沒有 `version` 子命令，驗證時改用 `etcdctl --version`。
- **不做**: 不預先下載 Kubernetes 映像、不執行 `kubeadm`，因為建立叢集由 `infra` 負責。

## R8. 固定版本的工具

- **Decision**: 版本、網址與 SHA-256 見 [data-model.md](./data-model.md#固定版本的工具)，都是 2026-12-30 查證的最新穩定版；
  kubectl 例外，取 1.37 的最新修補版，與節點的預設次版本一致。
  - 下載到 `/usr/local/bin` 內的暫存檔，比對通過才以改名取代；壓縮檔先比對再解開需要的那一個檔案。
  - 以工具自己的版本命令判斷目前版本，安裝後再讀回一次。
- **Rationale**: 改名是單一步驟，中斷時舊的檔案仍完整。實測：九個檔案在 Alpine 與三個 Ubuntu 都能執行，所以兩邊用同一個檔案。
  Alpine 自己的 `helm` 是 3.19，與 Ubuntu 沒有共同版本，所以不用套件庫。
- 實測（T015）：`vcluster --version` 與 `krew version` 會在家目錄建立檔案，所以查 `/usr/local/bin` 內工具的版本時使用暫時的 `HOME`。
- hadolint 2.19.0 在查證前一天才發佈；實作時若上游撤回或發佈修正版，改表中的版本即可。
- **Alternatives considered**: 每次下載上游的校驗碼檔來比對（下載內容與校驗碼會一起被替換）；以套件庫安裝（兩個發行版版本不同，違反 FR-011）。

## R9. kubectl、krew 與 kind

- **補全 Decision**: 以 `kubectl completion bash` 產生 `/usr/local/share/bash-completion/completions/kubectl`，並安裝 `bash-completion`。
  - 實測：四個系統登入的互動 Bash 都會載入。放在這裡只有用到時才載入，也不會被 ash 或 dash 讀取。
    舊腳本曾因放在 `/etc/profile.d/` 而讓 dash 執行 `/etc/profile` 失敗。
- **節點優先 Decision**: 以是否安裝 `kubectl` 套件判斷。有套件時單獨安裝一律略過；準備節點時，先安裝套件，成功後才移除 `/usr/local/bin/kubectl`。
  - 理由：`/usr/local/bin` 在 `PATH` 較前面，不移除就會蓋過節點的版本。先裝後刪，失敗時仍有 kubectl 可用。
- **krew Decision**: 先串接 `kubectl` 並安裝 `git`。下載一次並比對後，以各使用者的身分執行
  `krew install --manifest=<內嵌的檔案> --archive=<已比對的檔案>`。
  - 對象是 root，以及家目錄在 `/home/` 下且存在的使用者，與 002 的 `provision-ssh-keys` 相同。
  - 版本不同時，只刪除 krew 自己的收據、程式目錄與連結再安裝，保留使用者的其他外掛。
  - 理由：舊腳本的 `krew install krew` 會從線上索引取得當時的最新版，不是固定版本。實測：這個方式不需要索引就能安裝與重裝，
    其他外掛保留，之後 `kubectl krew install ctx` 會自動取得索引。索引是 git repo，所以要有 `git`。
  - 執行路徑加在 `PATH` 的後面。理由：外掛在任何位置都找得到，而家目錄內的檔案不會蓋過系統的命令。
- **整組工具 Decision**（T025）：`k8s-tools.sh` 的結尾只寫「都已就緒」，不寫 `成功：`。
  理由：每支腳本都自己讀回狀態並印出結果，而全部略過時沒有做事，不能回報成功。
- **kind Decision**: 有服務管理程式與 podman 時執行 `podman network create kind`；已存在就略過。
  - 不串接 `podman`：spec 要求沒有 podman 時照裝 kind 並略過這一步。舊腳本會一併安裝。
  - 22.04 建立後把設定檔的 `cniVersion` 由 `1.0.0` 改為 `0.4.0`。實測：該版的 podman 寫出的版本，它自己的網路外掛不支援，
    網路存在但容器不能使用；改掉後正常。

## R10. 實測環境

- **系統容器內的巢狀容器**（實測，四個系統結果）：

  | 項目 | 不允許巢狀 | 允許巢狀（`security.nesting=true`） |
  |---|---|---|
  | Docker 服務 | 執行中 | 執行中 |
  | CRI-O 服務 | 無法啟動（不支援 overlay） | 執行中，crictl 可連線 |
  | `podman network create` | 失敗（同上） | 成功 |
  | 以 Docker 執行容器 | 失敗 | Alpine、22.04、24.04 失敗（`runc` 不能寫入核心參數）；26.04 沒有測到 |
  | 以 Podman 執行容器 | 失敗 | 22.04、24.04 失敗（同上）；Alpine、26.04 當時缺少 `nft`，沒有再測 |

- **Decision**:
  - 案例增加選填欄位 `nesting`，只用於系統容器；`kind` 與 `kubernetes` 的系統容器案例使用它。沒有寫的案例，建立方式與 002 完全相同。
  - 系統容器只驗證軟體、設定檔、服務與 `kind` 網路；執行容器一律在 VM 驗證，SC-001 也由 VM 的結果判定。
  - VM 以案例的 `logins` 執行容器，驗證腳本只讀取輸出，因為驗證腳本 MUST NOT 改動系統。映像使用 001 釘住的 Alpine 映像。
- **Rationale**: FR-003 與 FR-010 要求系統容器內的 CRI-O 執行中、網路存在，沒有巢狀就做不到。全部改成允許巢狀會改變 002 紀錄當時的條件。
- **對使用者的影響**: 不允許巢狀的系統容器內，`kubernetes.sh` 會失敗；`kind.sh` 在已有 podman 時也會失敗。這是如實回報，不改成略過，寫在契約中。
- **校驗碼與版本不符的案例**: 前置腳本修改目標內那一份 `lib/`（`PROVISION_TEST_SET`），例如改錯校驗碼或把預設次版本改為別的值，不必架設假的伺服器。
  這是 002 已有的變數，不影響 repo 內的檔案。
- **驗證版本的方式**: 驗證腳本不能載入 `lib/`，所以把 `$PROVISION_TEST_SET/lib/tools.sh` 當成文字讀取期望的版本，不在驗證腳本另寫一份。
- **Alternatives considered**: 系統容器一律允許巢狀（改變 002 的條件）；系統容器不宣告（代表全部步驟都略過，與 US1-4 不符）。

## R11. 安裝時的環境變數

實測再次確認 002 的 R5：26.04 的系統容器中，安裝 `docker.io` 失敗，移除 `TERM` 後再試就成功。
所以 Ubuntu 的全部安裝都經由 `provision_apt_get`，不直接呼叫 `apt-get install`。

## 仍待確認的項目

三項都已在實作時實測：26.04 的名稱解析、先 Docker 後 Podman 的重開機見 R6；更換版本後服務的重新啟動見 R7。

實體機沒有實測環境，與 VM 走同一條路徑，由維護者確認。
