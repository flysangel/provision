# Tasks: 取用、發佈與驗證

**Input**: `specs/001-access-release-verify/` 的設計文件

**Prerequisites**: [plan.md](./plan.md)、[spec.md](./spec.md)、[research.md](./research.md)、[data-model.md](./data-model.md)、
[contracts/](./contracts/)、[quickstart.md](./quickstart.md)

**Tests**: 包含測試。plan 指定以 `unittest` 驗證，`plan-input.md` 要求版本規則使用共用測試案例。

**Format**: `[ID] [P?] [Story] 說明與檔案路徑`。`[P]` 表示改不同檔案、不依賴尚未完成的工作，相鄰的 `[P]` 可同時執行。

## 共同約定

各 task 都依下列約定，才能分開實作。前兩項與最後兩項是產生本清單時的決定，理由寫在同一項。

- 各命令模組提供 `main(args) -> int`（回傳結束碼），`release.py` 另提供 `affected_main(args)`。理由：`tools/__main__.py`
  可以一次寫完並延遲載入模組，之後各 task 不必同時修改它。
- 讀取 repo 內容的函式都接受專案根目錄參數。理由：單元測試與自我檢查要對暫時目錄執行同一份程式。
- 目標機器的檔案用 Bash（入口 `linux/run.sh` 用 POSIX sh）；維護工具只用 Python 標準函式庫。
- 輸出與文件使用繁體中文。
- 整組目錄的 `VERSION` 有兩行：第一行版本，第二行來源（`指定` 或 `自動選`）。實測組成的整組寫 `0.0.0-dev` 與 `指定`，
  `run.sh` 不對 `VERSION` 的內容做版本格式檢查。理由：data-model.md 要求記錄版本與來源但沒有定格式；逐行讀取在 sh
  最簡單，而 `0.0.0-dev` 是 research.md R11 指定的值，不符合 `X.Y.Z`。
- 實測紀錄的固定原因文字定義在 `tools/records.py` 的常數，其他模組只引用常數。理由：data-model.md 要求固定文字，
  且 repo 公開，紀錄不能帶入指令輸出。

## Phase 1: Setup

- [X] T001 [P] 建立 `pyproject.toml`（Python 3.12 以上、沒有任何依賴）、以 `uv lock` 產生 `uv.lock`，並建立空的 `tools/__init__.py` 與 `tests/__init__.py`
- [X] T002 [P] 建立 `.gitattributes`（`*.sh` 固定 LF）與 `.gitignore`（忽略 `__pycache__/`）

---

## Phase 2: Foundational

**Purpose**: 所有 User Story 共用的宣告解析、紀錄、索引與命令列。完成前不開始 User Story。

- [X] T003 [P] 依 `contracts/tools-cli.md` 在 `tools/__main__.py` 實作全部子命令（`doctor`、`check`、`selftest`、`test`、`verify`、`index`、`affected`、`release`）與參數，用法錯誤結束碼 2，模組延遲載入；`verify` 直接在此實作：依序執行 check、selftest、三層實測，任一步失敗即中止並列出沒有執行的步驟（FR-019、US2-13）；測試寫在 `tests/test_cli.py`（以假模組取代各命令）
- [X] T004 [P] 建立 `tools/platforms.json`：`alpine-3.25`、`ubuntu-22.04`、`ubuntu-24.04`、`ubuntu-26.04` 各自的欄位依 `data-model.md`「支援的系統版本」，容器映像來源依 research.md R8、VM 映像依 R10；digest 與校驗碼 MUST 向上游實際查得，不得填假值
- [X] T005 在 `tools/scripts.py` 實作腳本掃描、檔頭解析、`provision_run` 串接關係（含循環偵測）、內容指紋（`data-model.md`「內容指紋」）與產生 `SHA256SUMS` 內容（`data-model.md` 發佈版本.附件）；限制依 `data-model.md` 腳本.發行版、腳本.名稱、腳本.說明、腳本.支援的環境、腳本.供映像建置使用、腳本.串接的腳本；測試寫在 `tests/test_scripts.py`
- [X] T006 [P] 在 `tools/records.py` 實作紀錄的路徑、讀寫與「有效的通過紀錄」判定，欄位依 `data-model.md` 實測紀錄.schema、實測紀錄.script、實測紀錄.environment、實測紀錄.platform、實測紀錄.result、實測紀錄.reason、實測紀錄.fingerprint、實測紀錄.image、實測紀錄.finished_at；測試寫在 `tests/test_records.py`，含不記錄主機名稱、使用者名稱、路徑與輸出
- [X] T007 [P] 在 `tools/index.py` 實作產生 `linux/<發行版>/index.tsv` 與 `docs/scripts.md`（`data-model.md`「腳本索引」），並提供「是否為最新」的查詢給離線檢查；測試寫在 `tests/test_index.py`，含新增腳本後清單與索引都包含它（FR-008、US5-1）

**Checkpoint**: `uv run python -m unittest discover -s tests -t .` 全部通過。

---

## Phase 3: User Story 1 - 取用已發佈的腳本 (Priority: P1) 🎯 MVP

**Goal**: 不需登入就能以指定或最新的已發佈版本執行單支腳本，一趟只決定一次版本。

**Independent Test**: 以本機 HTTP 伺服器模擬兩個發佈版，指定與不指定版本執行 `demo-chain.sh`，核對版本行與實際內容。

### Tests for User Story 1

- [X] T008 [P] [US1] 依 `contracts/shared-cases.md` 建立 `tests/cases/version-rules.json`，涵蓋五條版本規則與三種 `expect.error`
- [X] T009 [P] [US1] 在 `tests/support.py` 建立共用測試輔助：以標準函式庫 HTTP 伺服器模擬 Release 與 raw 網址（含 `releases/latest` 轉址）、建立假的發佈版與 `os-release`、以 PATH 替身取代 `uname`、`apk`、`apt-get`；需要 POSIX shell 的測試在 Windows 上 skip
- [X] T010 [P] [US1] 在 `tests/test_version_rules.py` 分別以 `sh` 與 `bash` 執行 `tests/cases/version-rules.json` 的全部案例，並核對版本行文字
- [X] T011 [P] [US1] 在 `tests/test_run_access.py` 依 `contracts/access-cli.md` 測試 US1-1 到 US1-6、結束碼 2、3、4、版本行只印一次、不印出腳本參數，以及直接執行整組內的腳本

### Implementation for User Story 1

- [X] T012 [P] [US1] 依 `contracts/script-contract.md` 在 `linux/lib/common.sh` 實作 `provision_run`、`provision_require_root`、`provision_ok`、`provision_skip`、`provision_die`，以及非由入口啟動時改經 `run.sh` 重新執行（research.md R5、R6）
- [X] T013 [P] [US1] 建立 `linux/alpine/demo-base.sh`、`linux/alpine/demo-base.verify.sh`、`linux/alpine/demo-chain.sh`、`linux/alpine/demo-chain.verify.sh`：依 `contracts/script-contract.md`，只寫 `/var/lib/provision-demo/`，`demo-chain` 串接 `demo-base`，宣告三種環境且 `demo-chain` 為 `image-build yes`，驗證腳本輸出 `state:` 行
- [X] T014 [P] [US1] 建立 `linux/ubuntu/demo-base.sh`、`linux/ubuntu/demo-base.verify.sh`、`linux/ubuntu/demo-chain.sh`、`linux/ubuntu/demo-chain.verify.sh`，內容要求與 `linux/alpine/` 的示範腳本相同
- [X] T015 [US1] 在 `linux/run.sh` 實作參數解析、`--help`、支援版本清單、系統版本、x86-64 與發行版檢查，以及檢查通過後才補裝 bash、curl、CA 憑證（`contracts/access-cli.md` 行為順序 1 到 3、research.md R2）
- [X] T016 [US1] 在 `linux/run.sh` 實作決定版本、版本行、暫存目錄、下載與比對 `SHA256SUMS`、交給該版的 `run.sh`、串接沿用、整組目錄內執行（讀 `VERSION`），以及把 `download` 交給 `linux/lib/download.sh`（先比對校驗碼）；欄位依 `data-model.md` 一趟執行.版本、一趟執行.來源、一趟執行.校驗碼清單、一趟執行.已取得的檔案
- [X] T017 [US1] 執行 `uv run python -m tools index` 產生 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`，並讓 `tests/test_run_access.py` 與 `tests/test_version_rules.py` 全部通過

**Checkpoint**: US1 可用本機 HTTP 伺服器獨立驗證。

---

## Phase 4: User Story 2 - 在支援的環境驗證腳本 (Priority: P1)

**Goal**: 離線檢查、自我檢查與三層實測，推送時自動執行離線的部分。

**Independent Test**: 以正確、違反共同規矩、第二次結果不同的腳本分別執行離線檢查與實測判定。

- [X] T018 [US2] 在 `tools/environments/__init__.py` 定義環境介面（建立、複製檔案、執行指令、清除、缺少工具、映像識別、時限），並在 `tools/environments/local.py` 實作只在暫存目錄執行的本機版本（research.md R11）
- [X] T019 [P] [US2] 依 `contracts/script-contract.md`「離線檢查的規則」在 `tools/check.py` 實作全部代號，檢查完全部檔案才結束；測試寫在 `tests/test_check.py`（US2-1、US2-7、US2-8）
- [X] T020 [P] [US2] 在 `tools/judge.py` 實作 `test` 命令：組成與下載整組相同結構的腳本組、每支腳本與系統版本用全新環境、執行與驗證各兩次、比對 `state:` 行、總時限、指紋改變判失敗、失敗也清除、`--script` 過濾、寫入紀錄（`data-model.md`「結果的決定」）；測試寫在 `tests/test_judge.py`（US2-3 到 US2-6、US2-10 到 US2-12）
- [X] T021 [P] [US2] 在 `tools/environments/container.py` 實作 Podman 容器層（research.md R8：digest、`--cgroups=disabled`），缺少工具時回報失敗；以指令替身測試，寫在 `tests/test_env_container.py`
- [X] T022 [P] [US2] 在 `tools/environments/system_container.py` 實作 Incus 層（research.md R9，記錄映像 fingerprint），並建立 `docs/download-exceptions.md` 列出 Incus 映像來源的例外與理由；以指令替身測試，寫在 `tests/test_env_system_container.py`
- [X] T023 [P] [US2] 在 `tools/environments/vm.py` 實作 QEMU／KVM 層（research.md R10：校驗映像、全新 overlay、`cloud-localds`、一次性 SSH 金鑰、`doas` 或 `sudo` 提權、逾時不留下 VM）；以指令替身測試，寫在 `tests/test_env_vm.py`（US2-6、US2-12）
- [X] T024 [P] [US2] 在 `tools/selftest.py` 與 `tests/fixtures/selftest/` 實作自我檢查，案例至少涵蓋 `contracts/tools-cli.md`「selftest」所列各項，使用真正的 `tools/check.py`、`tools/judge.py` 與本機環境；測試寫在 `tests/test_selftest.py`（US2-9）
- [X] T025 [P] [US2] 在 `.github/workflows/check.yml` 設定所有分支每次 push 執行 check、selftest 與單元測試；第三方 action 以 commit SHA 釘住，ShellCheck 0.11.0 與 shfmt 3.8.0 下載後比對實際量測的校驗碼（research.md R13、R14）

**Checkpoint**: `check`、`selftest` 對本 repo 通過；三層實測的判定由單元測試涵蓋。

---

## Phase 5: User Story 3 - 核對過才發佈 (Priority: P2)

**Goal**: 只有受影響的腳本紀錄齊全且離線檢查全過時才發佈。

**Independent Test**: 以三支有串接關係的腳本，在紀錄齊全、缺一筆、實測後又修改三種情況執行發佈步驟。

- [X] T026 [US3] 在 `tools/release.py` 實作 `affected` 與 `release` 的四步核對（`contracts/tools-cli.md`「release」、research.md R15、R17），欄位依 `data-model.md` 發佈版本.版本號、發佈版本.是否不相容、發佈版本.有改動的腳本、發佈版本.受影響的腳本；無法得知上一版時失敗；測試寫在 `tests/test_release.py`，使用暫時的 git repo 與 `gh` 替身（US3-1 到 US3-4、US3-6 到 US3-8）
- [X] T027 [US3] 在 `tools/release.py` 實作說明與附件、`--dry-run`、以 `gh release create` 發佈並標為最新，欄位依 `data-model.md` 發佈版本.說明、發佈版本.附件；在 `tests/test_release.py` 補上 US3-5，含說明列出對應的 Alpine 版本

**Checkpoint**: US3 由單元測試獨立驗證，不建立真正的 Release。

---

## Phase 6: User Story 4 - 下載整組腳本 (Priority: P3)

**Goal**: 把整組腳本下載到目前目錄，不蓋掉使用者修改過的檔案。

**Independent Test**: 在空目錄下載一次，再於未修改、已修改、多出檔案三種情況重新下載。

- [X] T028 [US4] 依 `contracts/shared-cases.md` 建立 `tests/cases/set-refresh.json`，涵蓋 `data-model.md`「下載的整組」的每個狀態與下載中途失敗
- [X] T029 [P] [US4] 在 `tests/test_set_refresh.py` 使用 `tests/support.py` 執行全部案例，核對結束碼 5 的清單格式、`stop` 與 `fail` 後內容不變、下載的腳本可直接執行（US4-1 到 US4-4、SC-006）
- [X] T030 [P] [US4] 在 `linux/lib/download.sh` 實作下載整組：暫存資料夾下載並校驗後才替換、以舊複本的 `SHA256SUMS` 判斷修改、缺少與多出、`--force`、寫入 `VERSION`、補上執行權限（research.md R7、`contracts/access-cli.md`「下載整組」）

**Checkpoint**: US4 可用本機 HTTP 伺服器獨立驗證。

---

## Phase 7: User Story 5 - 查詢有哪些腳本與檢查開發環境 (Priority: P3)

**Goal**: 產生清單與索引，並檢查開發環境。清單與索引（US5-1）已在 T007 完成。

**Independent Test**: 在缺少一個必要命令與缺少一個實測工具的情況各執行一次環境檢查。

- [X] T031 [US5] 在 `tools/doctor.py` 實作環境檢查（`contracts/tools-cli.md`「doctor」、research.md R18：實測工具只查檔案是否存在，不執行、不安裝）；測試寫在 `tests/test_doctor.py`（US5-2、US5-3）

---

## Phase 8: Polish

- [X] T032 [P] 撰寫 `README.md`：取用指令（含 `images` 與 `infra` 用法與全新 Ubuntu 容器的注意事項）、下載整組、維護指令與發佈步驟
- [X] T033 依 `quickstart.md` 前置與第 1 節執行 `doctor`、單元測試、`check`、`selftest`，修正 `linux/`、`tools/`、`tests/` 中未通過的項目；索引過期時重新產生 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`

---

## Dependencies & Execution Order

- Setup → Foundational → User Stories → Polish。
- Foundational：T003、T004 可同時做；T005 之後 T006、T007 可同時做。
- US1：只依賴 Foundational。`linux/run.sh` 的 T015、T016 依序做，T017 最後。
- US2：依賴 Foundational；實測腳本組需要 US1 的 `linux/run.sh` 與 `linux/lib/common.sh`。T018 先做；T024 依賴
  T019、T020；T025 只寫設定檔，可與 T024 同時做。
- US3：依賴 Foundational 與 US2 的 `tools/check.py`。T026 → T027。
- US4：依賴 US1（`run.sh` 轉交 `download`、`tests/support.py`）。
- US5：只依賴 Foundational。

## Parallel Examples

```text
US1：T008 + T009 → T010 + T011 → T012 + T013 + T014 → T015 → T016 → T017
US2：T018 → T019 + T020 + T021 + T022 + T023 → T024 + T025
US3：T026 → T027（同一檔案，沒有可平行的工作）
US4：T028 → T029 + T030
US5：T031（只有一項；與 US3、US4 改不同檔案）
```

## Implementation Strategy

1. **MVP**：Setup、Foundational、US1。以本機 HTTP 伺服器驗證取用與版本規則。
2. 加入 US2，才能判斷腳本是否可發佈；US1 與 US2 同為 P1。
3. 加入 US3，之後由維護者發佈第一個版本。
4. 加入 US4、US5，最後做 Polish。

## Notes

下列事項需要維護者或 push 才能完成，不列為 task：

- 在維護者的機器安裝 Incus（research.md R9；目前系統容器層沒有實際執行過），並確認 Incus 下載映像時比對雜湊。
- 確認三個 Ubuntu 雲端映像能開機（research.md R10），並確認各層預設時限是否足夠。
- 依 `quickstart.md` 第 2 節執行三層實測與逾時驗收，commit `records/linux/` 的紀錄。
- push 後在 GitHub Actions 確認檢查自動執行（US2-2）。
- 合併到 `main` 後依 `quickstart.md` 第 3 節核對並發佈 `0.1.0`、`0.1.1`。
- 發佈後依 `quickstart.md` 第 4、5 節驗收 US1 與 US4。
- FR-006、FR-008、FR-019 通過上述驗證後才能當成事實。
- 示範腳本在 002 之後是否移除，由維護者決定（research.md R19）。

## Phase 9: Convergence

- [ ] T034 在 `linux/lib/download.sh` 讓下載的整組的 `VERSION` 也受修改檢查：把它的校驗碼列入該組的 `SHA256SUMS`，不再無條件視為已知檔案，使 `VERSION` 被修改或缺少時以結束碼 5 停止、列在「修改」或「缺少」且原有內容不變，`--force` 時才換新；`tools/scripts.py` 的 `set_manifest` 與 `tools/judge.py` 組成的整組維持與下載整組相同的結構；在 `tests/test_set_refresh.py` 補上 `VERSION` 被修改、缺少與指定覆蓋的測試，並讓既有案例的舊複本符合新的清單內容（目前修改 `VERSION` 後重新下載會以結束碼 0 直接蓋掉修改）per FR-007、SC-006、US4/AC3 (partial)
