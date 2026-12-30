# Tasks: Linux 開發工具

**Input**: `specs/004-linux-dev-tools/` 的設計文件

**Prerequisites**: [plan.md](./plan.md)、[spec.md](./spec.md)、[research.md](./research.md)、[data-model.md](./data-model.md)、
[contracts/scripts.md](./contracts/scripts.md)、[quickstart.md](./quickstart.md)

**Tests**: 包含測試。plan 指定以 `unittest` 驗證函式檔、以實測案例驗證腳本；測試與它驗證的程式寫在同一個 task，
改不同程式的 task 才不會改到同一個測試檔。

**Format**: `[ID] [P?] [Story] 說明與檔案路徑`。`[P]` 表示改不同檔案、不依賴尚未完成的工作，相鄰的 `[P]` 可同時執行。

## 共同約定

各 task 都依下列約定，才能分開實作。帶「理由」的項目是產生本清單時的決定。

### 目標端腳本

- 檔頭、嚴格模式、`lib/common.sh` 與驗證腳本依 001 的 `contracts/script-contract.md`；名稱、串接、宣告與供映像建置
  依 `contracts/scripts.md`「腳本與宣告」。每支都宣告 `container system-container vm`。有參數就停止。
- 函式檔不得載入其他函式檔；腳本自己以 `run.sh --fetch` 取得並載入需要的每一個，`lib/system.sh` 在前。
- Ubuntu 的安裝一律經由 `provision_install` 或 `provision_apt_get`。
- 輸出依 `contracts/scripts.md`「輸出」。回報成功前讀回實際狀態；重跑而沒有任何改動時只印「略過：」，
  MUST NOT 印「成功：」。
- 不修改 `linux/run.sh`、`tools/` 與既有的 `linux/lib/` 檔案。
- 函式名稱固定如下。理由：函式檔與載入它的腳本可分開實作。
  - `lib/dev-tools.sh`：`provision_dev_tool_version <工具>`、`provision_dev_tool_install <工具>`
    （有改動時 `PROVISION_CHANGED=1`，否則 `0`）。
  - `lib/nodejs.sh`：常數 `PROVISION_NODEJS_MAJOR`、`provision_nodejs_action`、`provision_nodejs_check_key`、
    `provision_nodejs_npm_config`。
  - `lib/java.sh`：`provision_java_default`（讀取目前的預設）、`provision_java_hold`（安裝前固定）、
    `provision_java_confirm`（安裝後確認並印出）。
- `lib/dev-tools.sh` 的固定版本表每個工具剛好一行，格式為 `<工具>|<版本>|<SHA-256>|<網址>`；
  `PROVISION_NODEJS_MAJOR=26` 單獨一行。理由：驗證腳本以文字讀取期望的值，前置腳本以 `sed` 改錯校驗碼。

### 案例與實測

- 每支腳本的案例在 `cases/linux/<發行版>/<名稱>.json`，需要前置時另有 `<名稱>.setup.sh`。宣告的每個環境在每個支援的
  系統版本至少一個案例，內容至少涵蓋 `quickstart.md` 第 3 節該腳本的列，寫法依 `contracts/scripts.md`「案例的寫法」。
- 別的版本、校驗碼不符與其他預先布置狀態的案例只在容器執行；VM 只驗證全新安裝與登入（research.md R11）。
- 前置腳本自己以套件管理或假的執行檔建立狀態，不執行其他受測腳本。
  理由：沒有串接的腳本不在內容指紋內，它改變時紀錄不會失效。
- 腳本的 task 完成前，以 `uv run python -m tools test <環境> --script <路徑>` 實測它宣告的每個環境（系統容器需要時用
  `sg incus-admin -c '<指令>'`）。每個 VM 用 2 GB，同時執行的 task 依可用記憶體分批。
  其他同時進行的 task 寫到一半的檔案使 `tools test` 無法讀取時，稍後重試，MUST NOT 修改別人的檔案。
- 實作期間寫出的 `records/` 不 commit，最後由 T021 產生全部紀錄。理由：之後修改函式檔會讓先前的紀錄失效。
- 每個 task 只 commit 自己列出的檔案。`linux/*/index.tsv`、`docs/scripts.md` 與 `research.md` 只在各階段結尾的 task
  與 Polish 修改。
- `[P]` 的腳本 task 發現函式檔有錯時不自行修改，回報後由該批結束時修正並重測受影響的腳本。
  理由：同時執行的 task 不改同一個檔案。

---

## Phase 1: Setup

沿用 001 到 003 的結構與工具，沒有初始化工作。

---

## Phase 2: Foundational

**Purpose**: 三個互不相依的函式檔，以及保護既有紀錄的測試。完成前不開始 User Story。

- [X] T001 [P] 在 `tests/test_scripts.py` 的 `test_repo_records_are_valid` 加入 003 腳本的紀錄（明列名稱，更新筆數），確認 001 到 003 的紀錄仍是有效的通過紀錄（quickstart.md 第 1 節）
- [X] T002 [P] 在新檔 `linux/lib/dev-tools.sh` 實作固定版本的表、讀取目前版本、下載比對、取代單一執行檔或整個目錄（research.md R5、R6、R10、R11；FR-009 到 FR-011）：表的值依 `data-model.md` 固定版本的工具.版本、固定版本的工具.下載網址、固定版本的工具.SHA-256，位置與版本來源依固定版本的工具.安裝位置、固定版本的工具.目前版本的來源，行為依它下方的「狀態」；gemini-cli 比對通過並備妥新目錄後才以 `npm uninstall -g` 移除舊的全域套件，`gemini.js` 設為可執行、`gemini` 是相對連結，查版本用暫時的 `HOME`。測試寫在新檔 `tests/test_dev_tools_lib.py`：表的格式、`linux/alpine/` 與 `linux/ubuntu/` 沒有另寫版本、網址、校驗碼或 Node.js 主版、校驗碼不符時原有的檔案與目錄不變、取代後沒有備份或暫存檔、放入失敗時還原
- [X] T003 [P] 在新檔 `linux/lib/nodejs.sh` 實作主版常數、動作判斷、金鑰指紋比對與 npm 全域設定（research.md R3、R4）：動作依 `data-model.md`「Node.js」動作表（每一格），指紋依 `data-model.md` 套件來源.主金鑰指紋，已是兩個 `false` 時不寫入 npm 設定。測試寫在新檔 `tests/test_nodejs_lib.py`，含指紋不符、多一把主金鑰時停止
- [X] T004 [P] 在新檔 `linux/lib/java.sh` 實作讀取預設的 `java`、安裝前固定、安裝後確認與印出（research.md R7；`data-model.md`「OpenJDK」主機狀態表）：Ubuntu 用 `update-alternatives --set`，Alpine 建立 `/usr/lib/jvm/forced-jvm` 且既有的有效連結不改；沒有預設時什麼都不固定。測試寫在新檔 `tests/test_java_lib.py`

**Checkpoint**: `uv run python -m unittest discover -s tests -t .` 與 `uv run python -m tools check` 通過。

---

## Phase 3: User Story 1 - 安裝兩個發行版共有的開發工具 (Priority: P1) 🎯 MVP

**Goal**: Alpine 與 Ubuntu 上可安裝 Node.js、Gemini CLI、OpenJDK 11 與 8、go-task，版本一致，裝好就能使用。

**Independent Test**: 兩個發行版的全新環境各自安裝每個工具，新登入的使用者執行版本指令並比對兩邊結果。

- [X] T005 [P] [US1] Node.js（research.md R3、R4；US1-1、FR-001、FR-002、SC-002）：`linux/alpine/nodejs.sh`、`linux/alpine/nodejs.verify.sh`、`linux/ubuntu/nodejs.sh`、`linux/ubuntu/nodejs.verify.sh`、`cases/linux/alpine/nodejs.json`、`cases/linux/alpine/nodejs.setup.sh`、`cases/linux/ubuntu/nodejs.json`、`cases/linux/ubuntu/nodejs.setup.sh`；使用 `linux/lib/nodejs.sh`；Ubuntu 來源依 `data-model.md` 套件來源.來源、套件來源.金鑰與它下方兩項規則，更新清單失敗時還原；案例含別的主版、`/usr/local/bin/node` 已存在（預期失敗）、指紋被改掉（只有 Ubuntu，預期失敗）
- [X] T006 [P] [US1] OpenJDK 11（research.md R7；US1-3、US1-4、FR-004）：`linux/alpine/openjdk-11.sh`、`linux/alpine/openjdk-11.verify.sh`、`linux/ubuntu/openjdk-11.sh`、`linux/ubuntu/openjdk-11.verify.sh`、`cases/linux/alpine/openjdk-11.json`、`cases/linux/alpine/openjdk-11.setup.sh`、`cases/linux/ubuntu/openjdk-11.json`、`cases/linux/ubuntu/openjdk-11.setup.sh`；套件依 `data-model.md` OpenJDK.Ubuntu、OpenJDK.Alpine；使用 `linux/lib/java.sh`
- [X] T007 [P] [US1] OpenJDK 8（同 T006）：`linux/alpine/openjdk-8.sh`、`linux/alpine/openjdk-8.verify.sh`、`linux/ubuntu/openjdk-8.sh`、`linux/ubuntu/openjdk-8.verify.sh`、`cases/linux/alpine/openjdk-8.json`、`cases/linux/alpine/openjdk-8.setup.sh`、`cases/linux/ubuntu/openjdk-8.json`、`cases/linux/ubuntu/openjdk-8.setup.sh`；套件依 `data-model.md` OpenJDK.Ubuntu、OpenJDK.Alpine；使用 `linux/lib/java.sh`
- [X] T008 [P] [US1] go-task 與 bash 補全（research.md R6；US1-3、US1-5、US1-6、FR-005）：`linux/alpine/go-task.sh`、`linux/alpine/go-task.verify.sh`、`linux/ubuntu/go-task.sh`、`linux/ubuntu/go-task.verify.sh`、`cases/linux/alpine/go-task.json`、`cases/linux/ubuntu/go-task.json`；使用 `linux/lib/dev-tools.sh`；兩支都標 `image-build yes`；補全位置依 `data-model.md`「目標機器上的檔案」，略過工具時仍補齊補全
- [X] T009 [US1] Gemini CLI（research.md R5；US1-2、US1-6、FR-003；依賴 T005）：`linux/alpine/gemini-cli.sh`、`linux/alpine/gemini-cli.verify.sh`、`linux/ubuntu/gemini-cli.sh`、`linux/ubuntu/gemini-cli.verify.sh`、`cases/linux/alpine/gemini-cli.json`、`cases/linux/ubuntu/gemini-cli.json`；先串接 `nodejs`，使用 `linux/lib/dev-tools.sh`；Ubuntu 安裝 `unzip`；驗證安裝目錄沒有 `package.json`
- [X] T010 [US1] 執行 `uv run python -m tools index` 更新 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`，並把與 `specs/004-linux-dev-tools/research.md` 不同或原本待確認的實測結果記在該檔

**Checkpoint**: `nodejs`、`gemini-cli`、`openjdk-11`、`openjdk-8`、`go-task` 兩個發行版共 10 支腳本的案例全部通過。

---

## Phase 4: User Story 2 - 安裝只在 Ubuntu 提供的開發環境 (Priority: P2)

**Goal**: Ubuntu 上可安裝 Go、Python 3 與 Hadoop 建置工具。

**Independent Test**: 每個支援的 Ubuntu 版本安裝後，以新登入的 shell 編譯一個 Go 程式、在虛擬環境安裝含 C 擴充的套件，
並確認建置工具可執行。

- [X] T011 [P] [US2] Go（research.md R10；US2-1、FR-006）：`linux/ubuntu/go.sh`、`linux/ubuntu/go.verify.sh`、`cases/linux/ubuntu/go.json`；使用 `linux/lib/dev-tools.sh`；寫入 `/etc/profile.d/provision-go.sh`（`data-model.md`「目標機器上的檔案」），略過工具時仍補齊；在 `tests/test_dev_tools_lib.py` 驗證以 dash 與 Bash 重複載入時不重複加入路徑；編譯並執行程式以 `logins` 進行
- [X] T012 [P] [US2] Python 3（research.md R8；US2-2、US2-4、FR-007）：`linux/ubuntu/python3.sh`、`linux/ubuntu/python3.verify.sh`、`cases/linux/ubuntu/python3.json`、`cases/linux/ubuntu/python3.setup.sh`；套件依 `data-model.md`「Python 3」清單；設定值依 `data-model.md` 全系統 pip 設定.global.timeout、全系統 pip 設定.global.index-url、全系統 pip 設定.global.require-virtualenv；案例含既有的其他 pip 設定保留
- [X] T013 [P] [US2] Hadoop 建置工具（research.md R9；US2-3、FR-008；依賴 T007）：`linux/ubuntu/hadoop-build.sh`、`linux/ubuntu/hadoop-build.verify.sh`、`cases/linux/ubuntu/hadoop-build.json`、`cases/linux/ubuntu/hadoop-build.setup.sh`；先串接 `openjdk-8`；套件依 `data-model.md`「Hadoop 建置套件」清單，驗證腳本逐項確認；案例含已有 OpenJDK 11 為預設時不變；VM 時間不足時調高 `--timeout`
- [X] T014 [US2] 執行 `uv run python -m tools index` 更新 `linux/ubuntu/index.tsv`、`docs/scripts.md`，並把與 `specs/004-linux-dev-tools/research.md` 不同或原本待確認的實測結果記在該檔

**Checkpoint**: `go`、`python3`、`hadoop-build` 的案例全部通過。

---

## Phase 5: User Story 3 - 在已有舊版本的機器上更新 (Priority: P2)

**Goal**: 固定版本的工具更新到目標版本、版本沒變時不重複安裝、校驗碼不符時原有的安裝不變。
行為已在 T002 與各腳本實作，本階段以實測案例驗證並修正。Node.js 換主版的案例在 T005。

**Independent Test**: 先布置別的版本，再執行兩次，核對輸出、最後版本與是否留下備份；再以錯誤的校驗碼執行一次。

下列案例都只在容器執行：別的版本換成目標版本、寫明原本的版本、沒有備份、第二次略過；校驗碼不符（預期失敗）時原有的安裝不變
（US3-1 到 US3-3、SC-003、SC-004）。

- [X] T015 [P] [US3] go-task 的更新案例（依賴 T008）：`cases/linux/alpine/go-task.json`、`cases/linux/alpine/go-task.setup.sh`、`cases/linux/ubuntu/go-task.json`、`cases/linux/ubuntu/go-task.setup.sh`、`linux/alpine/go-task.verify.sh`、`linux/ubuntu/go-task.verify.sh`，未通過時修正 `linux/alpine/go-task.sh`、`linux/ubuntu/go-task.sh`
- [X] T016 [P] [US3] Gemini CLI 的更新案例（依賴 T009）：`cases/linux/alpine/gemini-cli.json`、`cases/linux/alpine/gemini-cli.setup.sh`、`cases/linux/ubuntu/gemini-cli.json`、`cases/linux/ubuntu/gemini-cli.setup.sh`、`linux/alpine/gemini-cli.verify.sh`、`linux/ubuntu/gemini-cli.verify.sh`，未通過時修正 `linux/alpine/gemini-cli.sh`、`linux/ubuntu/gemini-cli.sh`；另含已用 npm 全域安裝別的版本，只留下新的一份
- [X] T017 [P] [US3] Go 的更新案例（依賴 T011）：`cases/linux/ubuntu/go.json`、`cases/linux/ubuntu/go.setup.sh`、`linux/ubuntu/go.verify.sh`，未通過時修正 `linux/ubuntu/go.sh`

**Checkpoint**: `go-task`、`gemini-cli`、`go` 的全部案例通過。

---

## Phase 6: Polish & Cross-Cutting Concerns

- [X] T018 [P] 在 `README.md` 加上開發工具腳本的用法與 `contracts/scripts.md`「使用上的限制」
- [ ] T019 依 `quickstart.md` 第 4 節在 Alpine 容器確認 go-task 的映像建置，以及 Alpine 拒絕只屬於 Ubuntu 的腳本，修正 `linux/` 內未通過的腳本或函式檔
- [ ] T020 依 `quickstart.md` 第 1 節執行單元測試、`check`、`selftest`，修正 `linux/`、`cases/`、`tests/` 未通過的項目；索引過期時重新產生 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`
- [ ] T021 依 `quickstart.md` 第 5 節執行 `uv run python -m tools verify`（可用 `test --script` 分批）與 `affected`，修正失敗的項目後重測，確認 001 到 003 的紀錄沒有失效，commit `records/linux/` 中由工具產生的紀錄（MUST NOT 手動修改）

---

## Dependencies & Execution Order

- Phase 2 → US1 → US2 → US3 → Polish。
- Foundational：T001 到 T004 可同時做。
- US1：T005 依賴 T003；T006、T007 依賴 T004；T008 依賴 T002。T005 到 T008 可同時做 → T009 → T010。
- US2：T011 依賴 T002；T012 只依賴沿用的結構；T013 依賴 T007。三者可同時做 → T014。
- US3：T015、T016、T017 分別依賴 T008、T009、T011，改不同檔案，可同時做。
- 各故事的結尾 task（T010、T014）改同一批索引檔，依序做。
- Polish：T018 可先寫；T019 → T020 → T021 依序做，且依賴全部 User Story。

## Parallel Examples

```text
Foundational：T001 + T002 + T003 + T004
US1：T005 + T006 + T007 + T008 → T009 → T010
US2：T011 + T012 + T013 → T014
US3：T015 + T016 + T017
```

## Implementation Strategy

1. **MVP**：Foundational 與 US1，兩個發行版共有的工具可單獨使用，含 `images` 需要的 go-task。
2. 加入 US2 的 Ubuntu 開發環境。
3. 以 US3 的案例確認更新行為，最後做 Polish，產生全部紀錄。

## Notes

下列事項需要維護者或 push 才能完成，不列為 task：

- 確認 Gemini CLI 沒有選用套件時的互動功能，需要登入帳號（research.md「仍待確認的項目」）。
- 需要時以清單實際編譯 Hadoop（research.md R9，不屬於自動驗證）。
- 在實體機確認（沒有實測環境）。
- push 後在 GitHub Actions 確認離線檢查、自我檢查與單元測試通過。
- 合併到 `main` 後執行 `release <版本> --dry-run` 核對，再決定是否發佈。
- 下游 `images`、`infra` 改用新的腳本名稱（research.md R1）。
