# Contract: 容器與 Kubernetes 腳本

使用者：手動執行的人、`images`、`infra`，以及 004、005 的腳本。取用方式、結束碼與共同寫法見
[001 的契約](../../001-access-release-verify/contracts/)；拒絕參數、輸出格式與環境的處理沿用
[002 的 scripts](../../002-linux-system-settings/contracts/scripts.md)。

## 腳本與宣告

每支在 Alpine 與 Ubuntu 都有，都宣告 `container`、`system-container` 與 `vm`。

| 腳本 | 做什麼 | 串接 | 供映像建置 | 需求 |
|---|---|---|---|---|
| `docker.sh` | Docker 與 Compose；Ubuntu 另含 buildx | 無 | 是 | FR-001 |
| `podman.sh` | Podman、skopeo、buildah、catatonit，以及核心模組與資源上限 | `swap-off`、`network` | 是 | FR-002 |
| `kubernetes.sh` | CRI-O、kubeadm、kubelet、kubectl、etcd 客戶端與節點設定 | `swap-off`、`network` | 否 | FR-003 到 FR-006、FR-015 |
| `kubectl.sh` | kubectl 與 bash 補全 | 無 | 是 | FR-007、FR-009、FR-015 |
| `krew.sh` | 為 root 與每個 `/home` 使用者安裝 krew | `kubectl` | 否 | FR-007、FR-009 |
| `kind.sh` | kind，並建立名為 `kind` 的容器網路 | 無 | 否 | FR-007、FR-010 |
| `kustomize.sh`、`kube-linter.sh`、`helm.sh`、`hadolint.sh`、`virtctl.sh`、`vcluster.sh` | 安裝同名的工具 | 無 | 否 | FR-007 |
| `k8s-tools.sh` | 依序安裝 kind、kubectl、krew、kustomize、kube-linter、helm、hadolint | 這七支 | 是 | FR-008 |

`k8s-tools.sh` 串接的任一支失敗就停止並回報失敗，之後的不執行。

## 帶入值

只有 `kubernetes.sh` 接受版本；規則見 [data-model.md](../data-model.md#帶入的值)。

```sh
# 使用這一版 provision 固定的次版本
sudo sh run.sh -v <版本> ubuntu/kubernetes.sh

# 指定次版本，或把已安裝的節點更換成這個次版本
export PROVISION_KUBERNETES_VERSION=1.36
sudo --preserve-env=PROVISION_KUBERNETES_VERSION sh run.sh -v <版本> ubuntu/kubernetes.sh
```

- 呼叫端 MUST NOT 指定其他工具的版本；要換版本就換 provision 的版本。
- `infra` 建議在運作中的節點不帶版本重跑：次版本相同時不會更動，不同時會停止。
- 更換版本只更換套件並重新載入服務；升級的順序與排空節點由 `infra` 負責。

## 輸出

除了 002 的 `成功：`、`略過：` 與 `錯誤：`，下列內容 MUST 出現：

| 情況 | 輸出 |
|---|---|
| 工具由別的版本換成目標版本 | 工具名稱、原本的版本與新的版本 |
| 工具已是目標版本 | `略過：`，寫明版本 |
| 主機有節點套件的 kubectl | `略過：`，寫明現有版本 |
| 準備節點時移除單獨安裝的 kubectl | 說明已移除與它的版本 |
| 節點是別的次版本而沒有指定 | `錯誤：`，寫明目前與預設的次版本，以及如何指定 |
| Alpine 沒有指定的次版本 | `錯誤：`，列出可用的次版本 |
| 沒有相同次版本的 CRI-O | `錯誤：`，寫明缺少的是 CRI-O |
| 金鑰的指紋不符 | `錯誤：`，寫明來源、預期與實際的指紋 |
| 先裝 Docker 再裝 Podman，且轉送被丟棄 | 以 `注意：` 開頭，提示重開機後 Podman 的容器才能連到外部 |

## 環境的限制

- 沒有服務管理程式：軟體與設定檔都會就位，其餘步驟標明「略過」，整體以 0 結束。
- 系統容器：Docker 可安裝並啟動服務。能不能執行容器由主機的設定決定，不在驗證範圍。
- 系統容器 MUST 允許巢狀（Incus 為 `security.nesting=true`）才能使用 `kubernetes.sh`，以及在已有 podman 時使用 `kind.sh`；否則會失敗。
- `podman.sh` 與 `kubernetes.sh` 會停用 swap 與 IPv6，因為它們串接 `swap-off` 與 `network`。

## 共用函式檔

| 檔案 | 提供 |
|---|---|
| `lib/container.sh` | 寫入並載入核心模組、寫入並套用資源上限、Alpine 的 shared 掛載服務 |
| `lib/kubernetes.sh` | 預設次版本、檢查帶入的版本、比較已安裝的次版本、比對金鑰指紋、CRI-O 與 crictl 的設定 |
| `lib/kubectl.sh` | 判斷是否有 kubectl 套件、產生補全 |
| `lib/tools.sh` | 固定版本的表、下載比對與取代、為一個使用者安裝 krew |

載入方式與離線檢查的規則沿用 002。函式檔不得載入其他函式檔，所以腳本 MUST 自己載入需要的每一個，且 `lib/system.sh` 在前。
