# Implementation Plan: Linux 容器與 Kubernetes 工具

**Branch**: `003-linux-container-k8s` | **Date**: 2026-12-30 | **Spec**: [spec.md](./spec.md)

**Note**: This template is filled in by the `/speckit-plan` command; its definition describes the execution workflow.

## Summary

在 Alpine 與 Ubuntu 上安裝容器引擎、Kubernetes 節點套件與 Kubernetes 工具，每個發行版 13 支腳本。

- **容器引擎**：Docker 與 Podman 都用發行版自己的套件庫。
- **Kubernetes 節點**：預設次版本 1.37。Alpine 用穩定版套件庫；Ubuntu 用上游套件庫，金鑰比對固定的指紋。
- **Kubernetes 工具**：九個工具的版本與校驗碼只寫在 `linux/lib/tools.sh`，兩個發行版安裝同一個檔案。
- **維護工具**：只替 002 的案例增加選填欄位 `nesting`，讓系統容器能驗證 CRI-O 與 `kind` 網路。

不修改 `linux/run.sh` 與既有的 `linux/lib/`，所以 001 與 002 的紀錄維持有效。技術決定、實測結果與 `plan-input.md` 的逐項對照見 [research.md](./research.md)。

## Technical Context

**Language/Version**: 目標機器：Bash 5；維護工具：Python 3.12 以上，以 uv 執行

**Primary Dependencies**: Python 只用標準函式庫。目標機器使用發行版套件庫、Kubernetes 與 CRI-O 的上游套件庫（只有 Ubuntu），
以及九個固定版本的直接下載。維護者的機器沒有新增外部命令

**Storage**: 檔案。目標機器上的檔案見 [data-model.md](./data-model.md)；案例與紀錄沿用 `cases/`、`records/`

**Testing**: `uv run python -m unittest discover -s tests -t .`（單元與本機整合測試；三層實測另以 `tools test` 執行）

**Target Platform**: x86-64 的 Alpine 3.25 與 Ubuntu 22.04、24.04、26.04；維護工具：Linux，單元測試也可在 Windows 執行

**Project Type**: 腳本庫加上維護用的命令列工具

**Performance Goals**: spec 沒有效能要求。套件管理的等待時限沿用 002 的 600 秒

**Constraints**: 第三方金鑰固定指紋；設定檔內嵌在 `.sh`；001 的發佈範圍、002 的案例流程與既有紀錄不變；維護工具沒有第三方依賴；
比對通過前不更動原有的安裝；不指定版本時不更動運作中節點的版本

**Scale/Scope**: 26 支腳本與成對的驗證腳本、4 個新的共用函式檔、每支腳本的案例定義，以及 `tools/` 的一個欄位

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| 原則 | Phase 0 前 | Phase 1 後 | 依據 |
|---|---|---|---|
| I. 文件語言 | 通過 | 通過 | 文件使用繁體中文，規範詞保留英文 |
| II. 內容有依據 | 通過 | 通過 | research 區分實測、查證與舊腳本，並列出三個待確認的項目 |
| III. 機密值與預設密碼 | 通過 | 通過 | 沒有密碼或機密值；金鑰指紋是公開資料 |
| IV. 公開 repo | 通過 | 通過 | 執行檔都在執行當下從上游下載，repo 不放第三方執行檔 |
| V. 以已發佈的版本取用 | 通過 | 通過 | 串接與函式檔都由 001 的入口取得，同一趟使用同一版本 |
| VI. 驗證過才發佈 | 通過 | 通過 | 新的函式檔與案例依 002 的規則納入指紋（R2、R10） |
| VII. 明確的支援平台 | 通過 | 通過 | 只支援 001 的四個系統版本，都有實測；實體機見下方風險 |
| VIII. 腳本的共同規矩 | 通過 | 通過 | 自己補齊前置、先判斷再改動、讀回狀態；沒做的步驟寫「略過」 |
| IX. 外部下載固定版本並驗證 | 通過 | 通過 | 九個下載都固定版本與 SHA-256；套件庫由簽章保證，第三方金鑰比對指紋（R4、R8）。沒有新的例外 |
| X. 實作語言 | 通過 | 通過 | 目標端是 Bash；OpenRC 服務與 `/etc/profile.d/` 是系統規定的 sh 寫法，內嵌在 `.sh`。維護工具是 Python |

沒有需要說明理由的違反項目。

## Project Structure

### Documentation (this feature)

```text
specs/003-linux-container-k8s/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── scripts.md           # 腳本、帶入值、輸出與環境的限制
│   └── test-cases.md        # 案例的 nesting 欄位與 003 的寫法
└── tasks.md                 # 由 /speckit-tasks 產生
```

### Source Code (repository root)

```text
linux/
├── run.sh                   # 不修改
├── lib/                     # 既有檔案不修改
│   ├── container.sh         # 新增：核心模組、資源上限、shared 掛載
│   ├── kubernetes.sh        # 新增：預設次版本、版本判斷、金鑰比對、CRI-O 設定
│   ├── kubectl.sh           # 新增：kubectl 套件的判斷與補全
│   └── tools.sh             # 新增：固定版本的表、下載與取代、krew
├── alpine/                  # 兩個發行版的名稱相同，每支都有成對的 .verify.sh
└── ubuntu/
    ├── docker.sh、podman.sh、kubernetes.sh
    ├── kind.sh、kubectl.sh、krew.sh、kustomize.sh、kube-linter.sh
    ├── helm.sh、hadolint.sh、virtctl.sh、vcluster.sh
    └── k8s-tools.sh

cases/linux/<發行版>/        # 每支腳本的案例與前置腳本

tools/
├── cases.py                 # 讀取與檢查 nesting
├── judge.py                 # 建立環境時傳入 nesting
└── environments/            # 系統容器依 nesting 加上設定；其他環境不受影響

tests/                       # 對應的單元測試
├── test_kubernetes_lib.py   # 新增：版本判斷與金鑰比對
└── test_tools_lib.py        # 新增：工具表、下載比對與取代

docs/scripts.md、linux/*/index.tsv   # 由 tools index 重新產生
README.md                    # 容器與 Kubernetes 腳本的用法、指定節點版本的方式
```

**Structure Decision**: 沿用 001 與 002 的結構，只增加既有種類的檔案，所以發佈範圍不變。

## 實作順序的依據

1. 先完成 `nesting`，因為 `kind` 與 `kubernetes` 在系統容器的驗證需要它。沒有這個欄位時的行為 MUST 先以現有測試確認不變。
2. `docker` 不依賴新的函式檔，可先獨立進行。`lib/container.sh` 完成後才能寫 `podman` 與 `kubernetes`。
3. `lib/tools.sh` 與 `lib/kubectl.sh` 完成後，各工具可同時進行；`krew` 在 `kubectl` 之後。
4. `k8s-tools` 最後，因為它串接七支腳本；任何一支改變都會讓它的紀錄失效。

## 風險與實作時要確認的事

| 項目 | 處理 |
|---|---|
| research 列出的三項待確認 | 寫對應的腳本時先以實測確認 |
| CRI-O 的簽章金鑰到 2027-04-22 為止 | 每次安裝都重新下載；上游換新金鑰時腳本會停止，由維護者確認後更新指紋（R4） |
| 上游移除舊的次版本，指定 1.36 的案例會失敗 | 改用當時仍存在的次版本；案例定義改變後依規則重測 |
| Alpine 3.25 只有一個 Kubernetes 次版本 | 「已裝別的次版本」以修改測試環境內的預設值驗證（R10） |
| 改一個工具的版本就要重測全部工具腳本 | 接受的代價（R2）；工具的案例多在容器層，可分批同時執行 |
| 實測依賴多個外部網站，下載量大 | 無法連線時實測會失敗，重測即可 |
| 實體機沒有實測環境 | 與 VM 走同一條路徑，由維護者在實體機確認 |
| `podman` 與 `kubernetes` 會停用 IPv6 與 swap | 來自串接的 002 腳本，寫在 [contracts/scripts.md](./contracts/scripts.md) |

## Complexity Tracking

沒有違反 constitution 的項目，不需填寫。
