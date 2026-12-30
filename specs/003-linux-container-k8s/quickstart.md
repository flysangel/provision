# Quickstart: 驗證 Linux 容器與 Kubernetes 工具

實作完成後依序執行。指令都從專案根目錄執行；腳本與案例的約定見 [contracts/](./contracts/)。

## 前置

與 [002 的 quickstart](../002-linux-system-settings/quickstart.md) 相同。還沒有 `incus-admin` 群組權限的 session，
系統容器的指令以 `sg incus-admin -c '<指令>'` 執行。

## 1. 不需容器或 VM 的檢查

三個指令互不相依，可以同時執行：

```sh
uv run python -m unittest discover -s tests -t .
uv run python -m tools check
uv run python -m tools selftest
```

預期：全部以 0 結束。單元測試涵蓋：

- 帶入的次版本格式，以及已安裝版本與目標版本的各種組合（[data-model](./data-model.md#kubernetes-節點) 的動作表）。
- 金鑰的指紋不符、多一把主金鑰時停止。
- 校驗碼不符時，原有的檔案不變；取代後沒有備份或暫存檔。
- 工具表的 kubectl 次版本等於預設的 Kubernetes 次版本；兩個發行版沒有另外寫版本。
- `nesting` 的格式檢查；沒有 `nesting` 時建立系統容器的命令不變。
- 001 與 002 的紀錄仍是有效的通過紀錄。

## 2. 單支腳本的實測

三層互不影響，可以同時執行；一次的 VM 數量依本機記憶體決定，每個 2 GB。

```sh
uv run python -m tools test container --script ubuntu/k8s-tools.sh --script alpine/k8s-tools.sh
uv run python -m tools test system-container --script ubuntu/kind.sh --script alpine/kind.sh
uv run python -m tools test vm --script ubuntu/kubernetes.sh --script alpine/kubernetes.sh
```

預期：每個案例與每個系統版本各有一行「通過」，結束碼為 0。

## 3. 案例與驗收情境

每支腳本的案例 MUST 至少涵蓋下表。

| 腳本 | 環境 | 案例 | 對應 |
|---|---|---|---|
| `docker` | VM | 執行容器與 Compose，Ubuntu 另有 buildx；重開機後服務仍在執行 | US1-1、SC-001 |
| `docker` | 容器、系統容器 | 軟體就位；容器內啟動服務標明「略過」，系統容器內服務執行中 | US1-3、US1-4 |
| `podman` | VM | 執行容器、連到外部、四個工具可用；swap、網路、核心模組與上限讀回；重開機後相同 | US1-2、SC-001 |
| `podman` | 容器、系統容器 | 設定檔就位；核心模組與 swap 標明「略過」 | US1-3、US1-4 |
| `kubernetes` | VM | 預設版本；重開機後 CRI-O 執行中、kubelet 仍設為開機啟動 | US2-1、SC-002 |
| `kubernetes` | VM，只有 Ubuntu | 指定 1.36 | US2-2 |
| `kubernetes` | VM | 指定不存在的次版本（預期失敗）；Alpine 列出可用的版本 | US2-3、US2-6 |
| `kubernetes` | VM，只有 Ubuntu | 沒有相同次版本的 CRI-O（預期失敗）；套件來源不變 | US2-3 |
| `kubernetes` | VM | 已裝別的次版本而沒有指定（預期失敗）；節點不變 | US2-4 |
| `kubernetes` | VM，只有 Ubuntu | 已裝 1.36，明確指定 1.37 | US2-5 |
| `kubernetes` | VM，只有 Ubuntu | 已裝較舊的修補版本，不指定而重跑：版本不變 | US2-7、SC-003 |
| `kubernetes` | VM | 先有單獨安裝的 kubectl：移除並說明 | US3-12 |
| `kubernetes` | 容器、系統容器（`nesting`） | 套件與設定檔就位；系統容器內 CRI-O 執行中 | FR-013 |
| `kubectl` | 三層 | 安裝與補全；新的 bash 登入後有補全 | US3-7 |
| `kubectl` | VM | 已是節點：略過並寫明版本 | US3-11 |
| `krew` | 三層 | 多個 `/home` 使用者登入後都能執行 `kubectl krew version` | US3-8 |
| `krew` | 容器 | 已安裝後新增使用者：只為新使用者安裝；別的版本換成目標版本，其他外掛保留 | Edge |
| `kind` | VM、系統容器（`nesting`） | 已有 podman：存在 `kind` 網路；VM 上以該網路執行容器 | US3-9 |
| `kind` | 三層 | 沒有 podman：照裝並標明「略過」 | Edge |
| 九個工具 | 三層 | 版本等於 `lib/tools.sh` 的值；第二次標明「略過」 | US3-1、US3-3、US3-6、SC-004 |
| 九個工具 | 容器 | 已有別的版本：換成目標版本、寫明原本的版本、沒有備份 | US3-4 |
| 九個工具 | 容器 | 校驗碼不符（預期失敗）：原有的檔案不變 | US3-5、SC-005 |
| `k8s-tools` | 三層 | 七個工具都可執行；容器內建立網路標明「略過」且整體成功 | US3-2、US3-10 |
| `k8s-tools` | VM | 已是節點：kubectl 不變，其他照裝 | US3-11 |
| `k8s-tools` | 容器 | 其中一個的校驗碼不符（預期失敗） | Edge |

## 4. 映像建置

以一般容器確認供映像建置的四支都能接續執行：

```sh
podman run --rm --cgroups=disabled -v "$PWD/linux:/src:ro" public.ecr.aws/docker/library/ubuntu:24.04 bash -c '
  cp -r /src /set && cd /set && printf "0.0.0-dev\n指定\n" >VERSION && touch SHA256SUMS &&
  for s in docker podman kubectl k8s-tools; do sh run.sh ubuntu/$s.sh || exit 1; done'
```

預期：以 0 結束；啟動服務、載入核心模組、停用 swap 與建立容器網路都標明「略過」。
Alpine 使用 `alpine:3.25`、`sh` 與 `alpine/` 的腳本。

## 5. 確認節點可以建立叢集（選用）

不屬於自動驗證，因為建立叢集由 `infra` 負責。在準備好的 VM 執行，用完即丟：

```sh
kubeadm init --cri-socket unix:///run/crio/crio.sock --pod-network-cidr 10.85.0.0/16
KUBECONFIG=/etc/kubernetes/admin.conf kubectl get nodes
```

預期：初始化成功，列出一個節點；還沒有安裝叢集網路，所以狀態是 `NotReady`。

## 6. 全部實測與發佈核對

```sh
uv run python -m tools verify
uv run python -m tools affected
```

預期：五個步驟全部通過並更新 `records/`；`affected` 列出 003 的 26 支腳本，001 與 002 的腳本沒有因此失效。
上一個已發佈的版本還不含 001 或 002 的腳本時，`affected` 也會把它們列為新增；是否失效以單元測試 `test_repo_records_are_valid` 為準。
