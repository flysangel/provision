# Tasks: Linux 容器與 Kubernetes 工具

**Input**: `specs/003-linux-container-k8s/` 的設計文件

**Prerequisites**: [plan.md](./plan.md)、[spec.md](./spec.md)、[research.md](./research.md)、[data-model.md](./data-model.md)、
[contracts/scripts.md](./contracts/scripts.md)、[contracts/test-cases.md](./contracts/test-cases.md)、[quickstart.md](./quickstart.md)

**Tests**: 包含測試。plan 指定以 `unittest` 驗證維護工具與函式檔、以實測案例驗證腳本；測試與它驗證的程式寫在同一個 task，
改不同程式的 task 才不會改到同一個測試檔。

**Format**: `[ID] [P?] [Story] 說明與檔案路徑`。`[P]` 表示改不同檔案、不依賴尚未完成的工作，相鄰的 `[P]` 可同時執行。

## 共同約定

各 task 都依下列約定，才能分開實作。帶「理由」的項目是產生本清單時的決定。

### 維護工具

- 只用 Python 標準函式庫。`tools/cases.py` 的 `Case` 增加 `nesting: bool = False`。
- `tools/judge.py` 只在案例的 `nesting` 為 `true` 時，把 `{**spec, "nesting": True}` 傳給 `Environment.create`；
  `tools/environments/system_container.py` 以 `spec.get("nesting")` 決定是否在 `incus launch` 加上
  `--config security.nesting=true`。理由：`create` 的簽章與其他實測層不必改，沒有 `nesting` 時傳入的內容與命令都不變。

### 目標端腳本

- 檔頭、嚴格模式、`lib/common.sh` 與驗證腳本依 001 的 `contracts/script-contract.md`；名稱、串接、宣告與供映像建置
  依 `contracts/scripts.md`「腳本與宣告」。每支都宣告 `container system-container vm`。有參數就停止。
- 函式檔不得載入其他函式檔；腳本自己以 `run.sh --fetch` 取得並載入需要的每一個，`lib/system.sh` 在前。
- Ubuntu 的安裝一律經由 `provision_install` 或 `provision_apt_get`（research.md R11）。
- 各環境做哪些步驟依 `data-model.md`「各環境的步驟」；略過的步驟各印一行原因。回報成功前讀回實際狀態；
  重跑而沒有任何改動時只印「略過：」，MUST NOT 印「成功：」。
- 函式名稱固定如下。理由：函式檔與載入它的腳本可分開實作。
  - `lib/container.sh`：`provision_container_modules`、`provision_container_limits`、
    `provision_container_rshared`（只用於 Alpine）。有改動時把 `PROVISION_CONTAINER_CHANGED` 設為 `1`。
  - `lib/kubectl.sh`：`provision_kubectl_packaged`（有 `kubectl` 套件時回傳 0）、`provision_kubectl_completion`
    （以參數指定的 kubectl 產生補全，有改動時 `PROVISION_CHANGED=1`）。
  - `lib/kubernetes.sh`：常數 `PROVISION_KUBERNETES_DEFAULT`、`provision_kubernetes_version`、
    `provision_kubernetes_action`、`provision_kubernetes_check_key`、`provision_kubernetes_config`。
  - `lib/tools.sh`：`provision_tool_version <工具>`、`provision_tool_install <工具>`、`provision_krew_install <使用者>`。
- `lib/tools.sh` 的固定版本表是一段文字，每個工具剛好一行，格式為 `<工具>|<版本>|<SHA-256>|<網址>`。
  理由：驗證腳本以文字讀取期望的版本，前置腳本以 `sed` 改錯校驗碼，都需要固定的寫法
  （`contracts/test-cases.md`「003 案例的寫法」）。`lib/kubernetes.sh` 的預設次版本同樣寫成單獨一行的
  `PROVISION_KUBERNETES_DEFAULT=1.37`。

### 案例與實測

- 每支腳本的案例在 `cases/linux/<發行版>/<名稱>.json`，需要前置時另有 `<名稱>.setup.sh`。宣告的每個環境在每個支援的
  系統版本至少一個案例，內容至少涵蓋 `quickstart.md` 第 3 節該腳本的列，寫法依 `contracts/test-cases.md`。
- 前置腳本自己以套件管理建立「已有 podman」「已有 Docker」「已是節點」等狀態，不執行其他受測腳本。
  理由：沒有串接的腳本不在內容指紋內，它改變時紀錄不會失效。
- 腳本的 task 完成前，以 `uv run python -m tools test <環境> --script <路徑>` 實測它宣告的每個環境（系統容器需要時用
  `sg incus-admin -c '<指令>'`）。每個 VM 用 2 GB，同時執行的 task 依可用記憶體分批。
  其他同時進行的 task 寫到一半的腳本使 `tools test` 無法讀取時，稍後重試，MUST NOT 修改別人的檔案。
- 實作期間寫出的 `records/` 不 commit，最後由 T030 產生全部紀錄。理由：之後修改函式檔會讓先前的紀錄失效。
- 每個 task 只 commit 自己列出的檔案。`linux/*/index.tsv`、`docs/scripts.md` 與 `research.md` 只在各階段結尾的 task 修改。
- `[P]` 的腳本 task 發現函式檔有錯時不自行修改，回報後由該批結束時修正並重測受影響的腳本。
  理由：同時執行的 task 不改同一個檔案。

---

## Phase 1: Setup

沿用 001 與 002 的結構與工具，沒有初始化工作。

---

## Phase 2: Foundational

**Purpose**: 實測工具的 `nesting` 欄位與兩個故事共用的函式檔。plan「實作順序的依據」要求先完成 `nesting`。
完成前不開始 User Story。

- [X] T001 [P] 在 `tools/cases.py` 依 `contracts/test-cases.md` 讀取與檢查 `nesting`（非布林、或 `environments` 不只 `system-container` 時回報；預設 `false`）；測試寫在 `tests/test_cases.py`
- [X] T002 [P] 在 `tools/environments/system_container.py` 依「共同約定」於 `spec` 有 `nesting` 時加上 `security.nesting=true`；在 `tests/test_env_system_container.py` 驗證有無 `nesting` 的命令，沒有時與修改前完全相同
- [X] T003 [P] 在 `tests/test_scripts.py` 驗證 `records/linux/` 中 001 與 002 腳本的紀錄仍是有效的通過紀錄（quickstart.md 第 1 節）
- [X] T004 在 `tools/judge.py` 依「共同約定」把案例的 `nesting` 傳給 `create`；測試寫在 `tests/test_judge.py`，含沒有 `nesting` 的案例傳入的 `spec` 不變
- [X] T005 [P] 在新檔 `linux/lib/container.sh` 實作核心模組、資源上限與 Alpine 的 shared 掛載服務（research.md R6、R7）：檔案路徑依 `data-model.md`「目標機器上的檔案」，參數與值依 `data-model.md` 資源上限與核心參數.參數、資源上限與核心參數.值；各環境寫檔或套用依「各環境的步驟」；系統容器內不因參數不可寫入而失敗
- [X] T006 [P] 在新檔 `linux/lib/kubectl.sh` 實作節點套件的判斷與 bash 補全（research.md R9；`data-model.md`「kubectl 的來源」），補全寫到 `/usr/local/share/bash-completion/completions/kubectl` 並安裝 `bash-completion`
- [X] T007 執行 `uv run python -m unittest discover -s tests -t .`、`uv run python -m tools check`、`uv run python -m tools selftest`，修正 `tools/`、`tests/`、`linux/lib/container.sh`、`linux/lib/kubectl.sh` 的問題

**Checkpoint**: 三個指令通過；001 與 002 的紀錄仍有效。

---

## Phase 3: User Story 1 - 安裝容器引擎 (Priority: P1) 🎯 MVP

**Goal**: 在兩個發行版安裝 Docker 或 Podman 後即可執行容器，映像建置時也能裝好。

**Independent Test**: 每個支援版本的 VM 安裝並執行一個容器；在映像建置與系統容器中安裝並檢查軟體、設定檔與輸出。

- [X] T008 [P] [US1] Docker（research.md R5；US1-1、US1-3、US1-4、FR-001、SC-001）：`linux/alpine/docker.sh`、`linux/alpine/docker.verify.sh`、`linux/ubuntu/docker.sh`、`linux/ubuntu/docker.verify.sh`、`cases/linux/alpine/docker.json`、`cases/linux/ubuntu/docker.json`；`image-build yes`；VM 以 `logins` 執行容器（001 釘住的 Alpine 映像）與 Compose
- [X] T009 [P] [US1] Podman（research.md R6；US1-2、US1-3、US1-4、FR-002、FR-013）：`linux/alpine/podman.sh`、`linux/alpine/podman.verify.sh`、`linux/ubuntu/podman.sh`、`linux/ubuntu/podman.verify.sh`、`cases/linux/alpine/podman.json`、`cases/linux/ubuntu/podman.json`，需要前置時加同名 `.setup.sh`；先串接 `swap-off`、`network`，使用 `linux/lib/container.sh`；`image-build yes`；偵測到先裝 Docker 且轉送被丟棄時印 `contracts/scripts.md`「輸出」的 `注意：`；依 research.md「仍待確認的項目」以完整套件加 Docker 在 26.04 VM 重測名稱解析，並確認重開機後恢復正常，把結果寫在回報中供 T010 記錄
- [X] T010 [US1] 執行 `uv run python -m tools index` 更新 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`，並在 `specs/003-linux-container-k8s/research.md` 的 R6 與「仍待確認的項目」記下 T009 的實測結果

**Checkpoint**: `docker.sh`、`podman.sh` 在三層案例全部通過。

---

## Phase 4: User Story 2 - 準備 Kubernetes 節點 (Priority: P1)

**Goal**: 以固定的預設次版本或指定的次版本準備節點，且不會意外更動運作中節點的版本。

**Independent Test**: 全新 VM 分別以預設版本、指定版本、不存在的版本執行；再於已裝別的次版本的節點上重跑。

- [X] T011 [US2] 在新檔 `linux/lib/kubernetes.sh` 實作「共同約定」列出的函式，測試寫在新檔 `tests/test_kubernetes_lib.py`：帶入值依 `data-model.md` 帶入的值.PROVISION_KUBERNETES_VERSION；預設依 `data-model.md` Kubernetes 節點.預設次版本；比對的套件依 Kubernetes 節點.節點套件、Kubernetes 節點.目前的次版本與它下方的動作表（涵蓋每一格）；金鑰檢查依 `data-model.md` 套件來源.主金鑰指紋（不符、多一把主金鑰時停止）；CRI-O 與 crictl 設定依 research.md R7 與 `data-model.md`「目標機器上的檔案」
- [X] T012 [P] [US2] Ubuntu 節點（research.md R4、R7；US2-1 到 US2-5、US2-7、US3-12、FR-003 到 FR-006、FR-015、SC-002、SC-003）：`linux/ubuntu/kubernetes.sh`、`linux/ubuntu/kubernetes.verify.sh`、`cases/linux/ubuntu/kubernetes.json`、`cases/linux/ubuntu/kubernetes.setup.sh`；串接 `swap-off`、`network`，載入 `lib/container.sh`、`lib/kubernetes.sh`、`lib/kubectl.sh`；來源依 `data-model.md` 套件來源.網址，帶入值含 `data-model.md` 帶入的值.PROVISION_WAIT_TIMEOUT；系統容器案例用 `nesting`；確認執行中更換版本後服務是否由套件自動重新啟動（research.md「仍待確認的項目」），沒有就由腳本重新啟動；依 quickstart.md 第 5 節在用完即丟的 VM 確認 `kubeadm init` 成功
- [X] T013 [P] [US2] Alpine 節點（research.md R7；US2-1、US2-3、US2-4、US2-6、US3-12、FR-003 到 FR-006、FR-015）：`linux/alpine/kubernetes.sh`、`linux/alpine/kubernetes.verify.sh`、`cases/linux/alpine/kubernetes.json`、`cases/linux/alpine/kubernetes.setup.sh`；串接與函式檔同 T012；沒有指定的次版本時列出可用版本且不用 edge；「已裝別的次版本」以前置腳本修改測試環境內的 `PROVISION_KUBERNETES_DEFAULT` 驗證（research.md R10）；系統容器案例用 `nesting`；依 quickstart.md 第 5 節在用完即丟的 VM 確認 `kubeadm init` 成功
- [X] T014 [US2] 執行 `uv run python -m tools index` 更新 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`，並在 `specs/003-linux-container-k8s/research.md` 的 R7 與「仍待確認的項目」記下更換版本時服務重新啟動的實測結果

**Checkpoint**: `kubernetes.sh` 在三層案例全部通過。

---

## Phase 5: User Story 3 - 安裝 Kubernetes 工具 (Priority: P2)

**Goal**: 九個工具可個別安裝、七個常用工具可一次安裝，兩個發行版版本相同。

**Independent Test**: 兩個發行版各裝一次整組與其餘單項工具並比對版本；再於已有舊版本的機器上重跑。

下列每個工具的 task 建立兩個發行版的腳本、成對的驗證腳本與案例定義，需要前置時另建同名的 `.setup.sh`。
每支都涵蓋 quickstart.md 第 3 節「九個工具」的三列（版本相同與重跑略過、取代別的版本且沒有備份、校驗碼不符時原檔不變；
US3-1、US3-3 到 US3-5、SC-004、SC-005）。

- [X] T015 [US3] 在新檔 `linux/lib/tools.sh` 依 research.md R8、R9 與 `data-model.md`「工具的狀態」實作固定版本的表、下載比對與取代、為一個使用者安裝 krew（manifest 的版本與校驗碼取自同一張表）：值依 `data-model.md` 固定版本的工具.版本、固定版本的工具.下載網址、固定版本的工具.SHA-256；測試寫在新檔 `tests/test_tools_lib.py`，含校驗碼不符時原檔不變、取代後沒有備份或暫存檔、kubectl 的次版本等於 `PROVISION_KUBERNETES_DEFAULT`、`linux/alpine/` 與 `linux/ubuntu/` 沒有另寫工具版本（FR-011、FR-012、FR-014）
- [X] T016 [P] [US3] kubectl 與補全（research.md R9；US3-7、US3-10、US3-11）：`linux/alpine/kubectl.sh`、`linux/alpine/kubectl.verify.sh`、`linux/ubuntu/kubectl.sh`、`linux/ubuntu/kubectl.verify.sh`、`cases/linux/alpine/kubectl.json`、`cases/linux/alpine/kubectl.setup.sh`、`cases/linux/ubuntu/kubectl.json`、`cases/linux/ubuntu/kubectl.setup.sh`；依 `data-model.md`「kubectl 的來源」，已是節點時略過；`image-build yes`
- [X] T017 [P] [US3] kind 與容器網路（research.md R9、R10；US3-9、FR-010）：`linux/alpine/kind.sh`、`linux/alpine/kind.verify.sh`、`linux/ubuntu/kind.sh`、`linux/ubuntu/kind.verify.sh`、`cases/linux/alpine/kind.json`、`cases/linux/alpine/kind.setup.sh`、`cases/linux/ubuntu/kind.json`、`cases/linux/ubuntu/kind.setup.sh`；不串接 `podman`；22.04 把 `cniVersion` 改為 `0.4.0`；有 podman 的系統容器案例用 `nesting`
- [X] T018 [P] [US3] kustomize：`linux/alpine/kustomize.sh`、`linux/alpine/kustomize.verify.sh`、`linux/ubuntu/kustomize.sh`、`linux/ubuntu/kustomize.verify.sh`、`cases/linux/alpine/kustomize.json`、`cases/linux/alpine/kustomize.setup.sh`、`cases/linux/ubuntu/kustomize.json`、`cases/linux/ubuntu/kustomize.setup.sh`
- [X] T019 [P] [US3] kube-linter：`linux/alpine/kube-linter.sh`、`linux/alpine/kube-linter.verify.sh`、`linux/ubuntu/kube-linter.sh`、`linux/ubuntu/kube-linter.verify.sh`、`cases/linux/alpine/kube-linter.json`、`cases/linux/alpine/kube-linter.setup.sh`、`cases/linux/ubuntu/kube-linter.json`、`cases/linux/ubuntu/kube-linter.setup.sh`
- [X] T020 [P] [US3] helm：`linux/alpine/helm.sh`、`linux/alpine/helm.verify.sh`、`linux/ubuntu/helm.sh`、`linux/ubuntu/helm.verify.sh`、`cases/linux/alpine/helm.json`、`cases/linux/alpine/helm.setup.sh`、`cases/linux/ubuntu/helm.json`、`cases/linux/ubuntu/helm.setup.sh`
- [X] T021 [P] [US3] hadolint：`linux/alpine/hadolint.sh`、`linux/alpine/hadolint.verify.sh`、`linux/ubuntu/hadolint.sh`、`linux/ubuntu/hadolint.verify.sh`、`cases/linux/alpine/hadolint.json`、`cases/linux/alpine/hadolint.setup.sh`、`cases/linux/ubuntu/hadolint.json`、`cases/linux/ubuntu/hadolint.setup.sh`
- [X] T022 [P] [US3] virtctl（US3-6；自行量測的校驗碼）：`linux/alpine/virtctl.sh`、`linux/alpine/virtctl.verify.sh`、`linux/ubuntu/virtctl.sh`、`linux/ubuntu/virtctl.verify.sh`、`cases/linux/alpine/virtctl.json`、`cases/linux/alpine/virtctl.setup.sh`、`cases/linux/ubuntu/virtctl.json`、`cases/linux/ubuntu/virtctl.setup.sh`
- [X] T023 [P] [US3] vcluster（US3-6）：`linux/alpine/vcluster.sh`、`linux/alpine/vcluster.verify.sh`、`linux/ubuntu/vcluster.sh`、`linux/ubuntu/vcluster.verify.sh`、`cases/linux/alpine/vcluster.json`、`cases/linux/alpine/vcluster.setup.sh`、`cases/linux/ubuntu/vcluster.json`、`cases/linux/ubuntu/vcluster.setup.sh`
- [X] T024 [US3] krew（research.md R9；US3-8、FR-009 與新增使用者的 Edge；依賴 T016）：`linux/alpine/krew.sh`、`linux/alpine/krew.verify.sh`、`linux/ubuntu/krew.sh`、`linux/ubuntu/krew.verify.sh`、`cases/linux/alpine/krew.json`、`cases/linux/alpine/krew.setup.sh`、`cases/linux/ubuntu/krew.json`、`cases/linux/ubuntu/krew.setup.sh`；串接 `kubectl` 並安裝 `git`；寫入 `/etc/profile.d/provision-krew.sh`；保留使用者的其他外掛
- [X] T025 [US3] 整組工具（US3-2、US3-10、US3-11、FR-008；依賴 T016 到 T024）：`linux/alpine/k8s-tools.sh`、`linux/alpine/k8s-tools.verify.sh`、`linux/ubuntu/k8s-tools.sh`、`linux/ubuntu/k8s-tools.verify.sh`、`cases/linux/alpine/k8s-tools.json`、`cases/linux/alpine/k8s-tools.setup.sh`、`cases/linux/ubuntu/k8s-tools.json`、`cases/linux/ubuntu/k8s-tools.setup.sh`；依 `contracts/scripts.md` 的順序串接七支，任一失敗就停止；`image-build yes`
- [ ] T026 [US3] 執行 `uv run python -m tools index` 更新 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`

**Checkpoint**: 九個工具與 `k8s-tools.sh` 在宣告的環境案例全部通過。

---

## Phase 6: Polish & Cross-Cutting Concerns

- [ ] T027 [P] 在 `README.md` 加上容器與 Kubernetes 腳本的用法、指定節點次版本的方式，以及 `contracts/scripts.md`「環境的限制」
- [ ] T028 依 `quickstart.md` 第 4 節在 Ubuntu 與 Alpine 容器接續執行供映像建置的四支腳本，修正 `linux/` 內未通過的腳本或函式檔
- [ ] T029 依 `quickstart.md` 第 1 節執行單元測試、`check`、`selftest`，修正 `linux/`、`cases/`、`tools/`、`tests/` 未通過的項目；索引過期時重新產生 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`
- [ ] T030 依 `quickstart.md` 第 6 節執行 `uv run python -m tools verify`（可用 `test --script` 分批）與 `affected`，修正失敗的項目後重測，確認 001 與 002 的腳本沒有失效，commit `records/linux/` 中由工具產生的紀錄（MUST NOT 手動修改）

---

## Dependencies & Execution Order

- Phase 2 → 各 User Story → Polish。
- Foundational：T001、T002、T003 可同時做 → T004（依賴 T001、T002）；T005、T006 可同時做 → T007。
- US1（T008 到 T010）：只依賴 Foundational。
- US2（T011 到 T014）：只依賴 Foundational。T011 → T012、T013 → T014。
- US3（T015 到 T026）：只依賴 Foundational；`PROVISION_KUBERNETES_DEFAULT` 的比對測試（T015）另依賴 T011。
  T015 → T016 到 T023 → T024 → T025 → T026。
- 各故事的結尾 task（T010、T014、T026）改同一批索引檔，依序做。
- Polish：T027 可先寫；T028 → T029 → T030 依序做，且依賴全部 User Story。

## Parallel Examples

```text
Foundational：T001 + T002 + T003 → T004；T005 + T006 → T007
US1：T008 + T009 → T010
US2：T011 → T012 + T013 → T014
US3：T015 → T016 + T017 + T018 + T019 + T020 + T021 + T022 + T023 → T024 → T025 → T026
```

## Implementation Strategy

1. **MVP**：Foundational 與 US1，可單獨安裝容器引擎。
2. 加入 US2 的節點準備，再加入 US3 的工具；每支腳本通過自己的案例即可使用。
3. 最後做 Polish，產生全部紀錄。

## Notes

下列事項需要維護者或 push 才能完成，不列為 task：

- 在實體機確認（沒有實測環境；plan「風險與實作時要確認的事」）。
- push 後在 GitHub Actions 確認離線檢查、自我檢查與單元測試通過。
- 合併到 `main` 後執行 `release <版本> --dry-run` 核對，再決定是否發佈。
- 下游 `images`、`infra` 改用新的腳本名稱（research.md R1）。
- CRI-O 的簽章金鑰到 2027-04-22；上游換新金鑰時由維護者確認後更新指紋（research.md R4）。
