# Tasks: Windows 系統設定

**Input**: `specs/006-windows-system-settings/` 的設計文件

**Prerequisites**: [plan.md](./plan.md)、[spec.md](./spec.md)、[research.md](./research.md)、[data-model.md](./data-model.md)、
[contracts/scripts.md](./contracts/scripts.md)、[contracts/tools-cli.md](./contracts/tools-cli.md)、
[contracts/test-cases.md](./contracts/test-cases.md)、[quickstart.md](./quickstart.md)

**Tests**: 包含測試。plan 指定以 `unittest` 驗證版本規則、舊複本處理、離線規則、紀錄、發佈與實機判定。
測試與它驗證的程式寫在同一個 task，改不同程式的 task 才不會改到同一個測試檔。

**Format**: `[ID] [P?] [Story] 說明與檔案路徑`。`[P]` 表示改不同檔案、不依賴尚未完成的工作，相鄰的 `[P]` 可同時執行。

## 共同約定

各 task 都依下列約定，才能分開實作。帶「理由」的項目是產生本清單時的決定。

### 環境限制

- 開發機器是 Linux，沒有 Windows PowerShell 5.1，也沒有 Windows 映像。MUST NOT 安裝 `swtpm`、FreeRDP 或下載 Windows 映像。
- 需要 PowerShell 5.1 的測試在 Linux 標為 skip，在 Windows 找不到 `powershell.exe` 是失敗。回報時 MUST 寫明這些測試與
  `.ps1` 的語法沒有執行過，MUST NOT 寫成已驗證。理由：原則 II。
- Windows 的行為依 [research.md](./research.md) 的「待確認」處理：不寫成事實。

### 目標端腳本

- 檔頭、編碼、`param` 與嚴格模式依 `contracts/scripts.md`「撰寫腳本的約定」；行為順序、輸出與結束碼依同檔。
- 共用函式的名稱與結果檔的傳遞方式由 T006 在 `windows/lib/common.ps1` 定義並寫在檔內註解，之後的腳本照用。
- 腳本的 task 只寫 `common begin` 與 `common end` 兩行標記，區段保持空白，不執行 `tools embed`；由該階段的收尾 task 寫入。
  理由：`embed` 改全部腳本，同時執行的 task 會互相覆蓋。
- 預設值以系統識別字為鍵內嵌在各腳本。尚未量測的系統沒有預設值：記錄遺失時的還原 MUST 在改動前停止並回報失敗，說明尚未量測。
  `data-model.md`「記錄遺失時的預設值」已確定的項目（自動更新、IPv6）直接使用。
  理由：原則 II 與 VIII，不能以猜測的值改動系統後回報成功；plan 的風險表寫明量測前「記錄遺失」的案例不能通過。

### 選單與旗標的格式

- `windows/flags.json`：`{"<項目>": true|false}`。
- `windows/menu.json`：陣列，每個元素 `{"name", "summary", "platforms": [系統識別字]}`，順序就是套用順序。
  理由：`data-model.md`「設定項目」只規定欄位內容，`provision.ps1`、`menu.ps1` 與 `check` 分開實作需要固定的鍵名。

### 實測工具的介面

- `tools/windows_judge.py` 只透過下列介面使用環境，`tools/environments/windows_vm.py` 實作它；理由：兩者可分開實作，自我檢查用假的工作階段。
  - `missing_tools() -> list[str]`、`base_problem(platform) -> str | None`（`records` 的固定原因）、
    `open_session(root, platform, stage, deadline) -> Session`。
  - `Session.run(path, args, via="serial") -> (結束碼, 輸出)`、`Session.reboot()`、`Session.delete_record(item)`、
    `Session.remote_login_check() -> bool`、`Session.close()`。`path` 相對於 `stage`。
  - `stage` 是送進 VM 的目錄：`windows/` 的發佈檔案與驗證腳本（同一層），以及 `cases/` 下的前置與改變腳本。
- 例外沿用 `tools/environments/__init__.py` 的 `CreateFailed`、`RebootFailed`、`Timeout` 與 `Deadline`。

### 其他

- 不修改 `linux/`、`cases/linux/` 與 `records/linux/`。理由：plan-input 要求 Linux 的紀錄與判定不變。
- 不手寫 `records/windows/`；本清單的 task 不會產生任何 Windows 紀錄。
- 每個 task 只 commit 自己列出的檔案。

---

## Phase 1: Setup

- [X] T001 在 `.gitattributes` 加上 `*.ps1 text eol=lf` 並寫明理由（research.md R12）

---

## Phase 2: Foundational

**Purpose**: 全部 User Story 共用的掃描、紀錄、命令入口、案例格式與共用區段。完成前不開始 User Story。

- [X] T002 [P] 在 `tools/records.py` 接受 `windows/<名稱>.ps1`、紀錄路徑 `records/windows/<名稱>/vm--<系統>.json`，並加入 `contracts/test-cases.md`「結果」的五個原因；`schema` 與欄位不變。測試寫在 `tests/test_records.py`；在 `tests/test_scripts.py` 的 `test_repo_records_are_valid` 加入 005 腳本的紀錄，確認既有 Linux 紀錄仍有效
- [X] T003 [P] 新檔 `tools/windows_scripts.py` 與 `tools/windows-platforms.json`：掃描腳本與檔頭（`data-model.md` 設定項目.說明、設定項目.需要重開機、名稱規則）、支援清單、內容指紋（`data-model.md`「內容指紋」）、發佈檔案與 `SHA256SUMS` 的行、`embed`、`windows-syntax`（`contracts/tools-cli.md`）。JSON 的欄位依 `data-model.md`「實測用的資料」：`sha256` 與未量測的大小是 `null`；Windows 10 的評估天數未查證，暫用 90 並在 `specs/006-windows-system-settings/research.md` R11 註明。測試寫在新檔 `tests/test_windows_scripts.py`
- [X] T004 [P] 在 `tools/__main__.py` 加入 `embed`、`windows-syntax`（`windows_scripts`）、`windows-image measure|build|remove`（`windows_image`）、`test windows-vm` 與 `--script`、`--platform`、`--timeout`（`windows_judge`），`verify` 最後加上 `test windows-vm`（contracts/tools-cli.md）；模組執行到該命令才載入。測試寫在 `tests/test_cli.py`
- [X] T005 [P] 新檔 `tools/windows_cases.py`：讀取與檢查 `cases/windows/`（contracts/test-cases.md「案例檔」的每個欄位、不認得的欄位與檔案是錯誤、每個項目每個系統至少一個 `roundtrip`）。測試寫在新檔 `tests/test_windows_cases.py`（依賴 T003）
- [X] T006 [P] 新檔 `windows/lib/common.ps1`：`contracts/scripts.md`「單支腳本的行為順序」步驟 1 到 4、64 位元與系統版本（`data-model.md`「支援的系統」，寫成 `tools/windows_scripts.py` 讀得到的單一清單）與權限檢查、下載與比對、暫存目錄、輸出與結束碼、結果檔、登錄值的讀取與設回，以及原值記錄與狀態轉換（`data-model.md`「原值記錄」：原值記錄.schema、原值記錄.item、原值記錄.platform、原值記錄.recorded_at、原值記錄.original、原值記錄.Status、原值記錄.RecordSha256、原值記錄.Installed、原值記錄.Version、`.pending` 規則、目錄與登錄機碼的權限）（依賴 T003）

**Checkpoint**: `uv run python -m unittest discover -s tests -t .` 與 `uv run python -m tools check` 通過。

---

## Phase 3: User Story 1 - 單獨套用一項設定 (Priority: P1) 🎯 MVP

**Goal**: 只取得一支腳本就能在支援的系統上套用，不需操作，版本規則與 001 相同。

**Independent Test**: 在支援版本的乾淨 VM 上逐項只取得該項腳本並套用兩次，需要時重開機，以驗證腳本讀回（實機部分受阻，見 Notes）。

每支腳本的套用與還原在同一個檔案（research.md R1），所以 T008 到 T014 同時寫 `apply` 與 `restore`、原值、驗證腳本與案例。
案例至少涵蓋 `contracts/test-cases.md`「必要的案例」中該腳本的列與「全部設定項目」兩列。

- [X] T007 [P] [US1] 新檔 `tests/windows_support.py`（Windows 的假發佈內容與以 `powershell.exe` 執行腳本）與 `tests/test_windows_version_rules.py`：逐案讀取 `tests/cases/version-rules.json`，全部執行，不複製、不略過案例；另測版本行、不支援的版次在改動前以 3 結束、自己內容與該版不同時改執行該版（US1-4 到 US1-7；FR-001、FR-021）
- [X] T008 [P] [US1] 7-Zip（research.md R8；US1-9、US1-10、US2-3；FR-007）：`windows/7zip.ps1`、`windows/7zip.verify.ps1`、`cases/windows/7zip.json`、`cases/windows/7zip.*.setup.ps1`、`cases/windows/7zip.*.change.ps1`；「本專案裝的是舊版」用的舊版 MSI 自行下載量測 SHA-256，記在 `specs/006-windows-system-settings/research.md` R8
- [X] T009 [P] [US1] 檔案總管、休眠與 pagefile（research.md R5；FR-008、FR-016）：`windows/system-tweaks.ps1`、`windows/system-tweaks.verify.ps1`、`cases/windows/system-tweaks.json`、`cases/windows/system-tweaks.*.setup.ps1`、`cases/windows/system-tweaks.*.change.ps1`；值依 `data-model.md`「system-tweaks」
- [X] T010 [P] [US1] TLS（research.md R6；US1-3；FR-009、FR-010）：`windows/tls.ps1`、`windows/tls.verify.ps1`、`cases/windows/tls.json`、`cases/windows/tls.*.setup.ps1`、`cases/windows/tls.*.change.ps1`；原值範圍依 `data-model.md`「tls 的原值範圍」
- [X] T011 [P] [US1] IPv6（research.md R8；US2-1；FR-011）：`windows/ipv6.ps1`、`windows/ipv6.verify.ps1`、`cases/windows/ipv6.json`、`cases/windows/ipv6.*.setup.ps1`、`cases/windows/ipv6.*.change.ps1`
- [X] T012 [P] [US1] 電源（research.md R8；FR-013、FR-016）：`windows/power.ps1`、`windows/power.verify.ps1`、`cases/windows/power.json`、`cases/windows/power.*.setup.ps1`、`cases/windows/power.*.change.ps1`
- [X] T013 [P] [US1] OpenSSH（research.md R9；US1-8、US2-3；FR-012、FR-017；Edge：WSUS、經 SSH 還原）：`windows/openssh.ps1`、`windows/openssh.verify.ps1`、`cases/windows/openssh.json`、`cases/windows/openssh.*.setup.ps1`、`cases/windows/openssh.*.change.ps1`
- [X] T014 [P] [US1] 停用自動更新（research.md R8；US1-11；FR-014、FR-016）：`windows/windows-update.ps1`、`windows/windows-update.verify.ps1`、`cases/windows/windows-update.json`、`cases/windows/windows-update.*.setup.ps1`、`cases/windows/windows-update.*.change.ps1`
- [X] T015 [US1] 執行 `uv run python -m tools embed` 寫入 `windows/*.ps1` 的共用區段，確認 `tools/windows_cases.py` 對 `cases/windows/` 沒有問題，修正 T008 到 T014 回報的 `windows/lib/common.ps1` 或 `tools/windows_scripts.py` 問題（依賴 T008 到 T014）

**Checkpoint**: 七支腳本、驗證腳本與案例齊全；Linux 可執行的測試通過。

---

## Phase 4: User Story 2 - 還原成套用前的狀態 (Priority: P1)

**Goal**: 還原設回第一次套用前的值，沒套用過就略過，不移除原有的軟體。

**Independent Test**: 先把機器改成非預設值，套用兩次後還原，比對還原後與套用前的值（實機部分受阻，見 Notes）。

- [X] T016 [P] [US2] 新檔 `tests/test_windows_state.py`：在 Windows 上以暫存的狀態目錄與 `HKCU` 下的測試機碼，驗證 `data-model.md`「狀態轉換」表的每一列與 `.pending` 的中斷情形（FR-015、FR-016）；需要時讓 `windows/lib/common.ps1` 能替換這兩個位置
- [X] T017 [US2] 逐支對照 `data-model.md`「設定項目的預期狀態」的原值欄與 FR-015 到 FR-017（US2-1 到 US2-6、Edge：還原兩次、記錄遺失），修正 `windows/7zip.ps1`、`windows/system-tweaks.ps1`、`windows/tls.ps1`、`windows/ipv6.ps1`、`windows/power.ps1`、`windows/openssh.ps1`、`windows/windows-update.ps1` 與 `cases/windows/` 的缺漏，再執行 `tools embed`（依賴 T016）

**Checkpoint**: 每支腳本的還原都有對應的原值欄位與案例。

---

## Phase 5: User Story 3 - 整批套用、整批還原與勾選 (Priority: P2)

**Goal**: 依旗標整批套用與還原、下載整包、以本機網頁勾選。

**Independent Test**: 關閉一項旗標並讓另一項必定失敗，執行整批套用與還原，核對結果清單。

- [X] T018 [P] [US3] 新檔 `windows/flags.json` 與 `windows/menu.json`（格式見「選單與旗標的格式」；`data-model.md` 設定項目.旗標、設定項目.選單項目；FR-003、FR-006）
- [X] T019 [P] [US3] 整批入口與下載整包（research.md R15；US3-1、US3-2、US3-5 到 US3-12；FR-002、FR-003、FR-005、FR-006）：`windows/provision.ps1`、`windows/provision.verify.ps1`、`cases/windows/provision.json`、`cases/windows/provision.*.setup.ps1`；新檔 `tests/test_windows_provision.py` 以替身項目腳本驗證順序、旗標、`-Only`、結果清單與結束碼
- [X] T020 [P] [US3] 勾選選單（research.md R7；US3-3、US3-4；FR-004）：`windows/menu.ps1`、`windows/menu.verify.ps1`、`cases/windows/menu.json`、`cases/windows/menu.*.setup.ps1`
- [X] T021 [P] [US3] 新檔 `tests/test_windows_set_refresh.py`：逐案讀取 `tests/cases/set-refresh.json`，對 `provision.ps1 download` 全部執行，不複製、不略過（US3-8 到 US3-10；FR-002）；需要的假發佈內容寫在本檔
- [X] T022 [US3] 執行 `uv run python -m tools embed` 寫入 `windows/provision.ps1`、`windows/menu.ps1`，確認兩者與 `windows/flags.json`、`windows/menu.json` 一致（依賴 T018 到 T021）

**Checkpoint**: `windows/` 的發佈檔案齊全。

---

## Phase 6: User Story 4 - 自動驗證 Windows 設定 (Priority: P2)

**Goal**: 離線與推送時的檢查、實機驗證工具與發佈核對。

**Independent Test**: 以假的工作階段跑「正確」與「還原不完整」兩個案例核對判定；缺任一紀錄時拒絕發佈。

- [X] T023 [P] [US4] 新檔 `tools/windows_check.py`：`contracts/tools-cli.md`「check」表的全部規則（FR-018；US4-4、US4-5）。新檔 `tests/test_windows_check.py`，每一條規則至少一個違規案例，並指出檔案或項目
- [X] T024 [P] [US4] 在 `tools/index.py` 加上 `docs/scripts.md` 的 Windows 一節並更新該檔；測試寫在 `tests/test_index.py`
- [X] T025 [P] [US4] 在 `tools/release.py` 加上 Windows 的指紋與受影響計算、紀錄核對、`check` 與 `windows` 兩個 GitHub Actions 工作的核對、附件、`SHA256SUMS` 與說明的支援系統和實測版次（research.md R14；FR-020、US4-3、US4-6）；Linux 的結果不變。測試寫在 `tests/test_release.py`
- [X] T026 [P] [US4] 在 `.github/workflows/check.yml` 加上 `windows` 工作：固定版本的 Windows runner、與 `check` 工作相同的固定版本 action，執行 `windows-syntax` 與單元測試（research.md R12；quickstart.md 第 2 節）
- [X] T027 [P] [US4] 新檔 `tools/windows_judge.py`：`contracts/test-cases.md` 的 `roundtrip`、`script`、「結果」，每步讀回、時限、寫紀錄與 `--platform`（FR-019；US4-1、US4-2）。新檔 `tests/test_windows_judge.py` 以假的工作階段涵蓋流程的每一步失敗
- [X] T028 [P] [US4] 新檔 `tools/environments/windows_vm.py` 與 `tools/environments/windows/`（開機時以 SYSTEM 啟動的代理程式、四個系統的應答檔範本）：QEMU、序列埠協定（長度與雜湊）、唯讀光碟、overlay、重開機、`via` 的三種啟動、22 埠登入、假的發佈站台（research.md R9、R10、R11）。新檔 `tests/test_env_windows_vm.py` 以替身命令與替身 socket 驗證
- [X] T029 [P] [US4] 在 `tools/doctor.py` 提示缺少的 `genisoimage`、`swtpm` 與 OVMF，不影響結束碼、不安裝；測試寫在 `tests/test_doctor.py`
- [ ] T030 [US4] 在 `tools/check.py` 接上 `windows_check` 與 `windows_cases`；測試寫在 `tests/test_check.py`（依賴 T023）
- [ ] T031 [US4] 新檔 `tools/windows_image.py`：`measure`、`build`、`remove`（contracts/tools-cli.md「windows-image」；research.md R11），沒有下載功能，`sha256` 為 `null` 時在建立任何檔案前停止。新檔 `tests/test_windows_image.py`（依賴 T028）
- [ ] T032 [US4] 在 `tools/selftest.py` 與 `tests/fixtures/selftest/` 加入假工作階段的四個案例（正確、還原不完整、第二次套用後改變、從未套用卻沒有略過；research.md R13）；測試寫在 `tests/test_selftest.py`（依賴 T027、T030）

**Checkpoint**: `uv run python -m tools check`、`selftest` 與單元測試在 Linux 通過。

---

## Phase 7: Polish & Cross-Cutting Concerns

- [ ] T033 [P] 在 `README.md` 加上 Windows 腳本的取用、整批、選單、還原、限制（research.md R5、R7、R8、R9）與「實機驗證尚未完成，還不能發佈」
- [ ] T034 [P] 檢查 `tests/` 的既有測試，依賴 POSIX 的部分在 Windows 以寫明原因的 skip 標示，不改變在 Linux 執行的內容（research.md R12「測試的分工」；`tests/test_*.py`）
- [ ] T035 依 `quickstart.md` 第 1 節執行單元測試、`check`、`selftest`，修正 `windows/`、`cases/windows/`、`tools/`、`tests/` 未通過的項目；確認 `linux/` 沒有改動、Linux 紀錄仍有效；把 FR-018 的違規案例結果與仍待確認的事寫回 `specs/006-windows-system-settings/research.md`

---

## Dependencies & Execution Order

- Setup → Foundational → US1 → US2 → US3 → US4 → Polish。US2 依賴 US1 的腳本；US3 依賴七支腳本；
  US4 的 T023、T027、T028 只依賴 Foundational，可以提前，但 T024、T030、T032 需要 `windows/` 齊全才能通過。
- Foundational：T002、T003、T004 可同時做 → T005、T006。
- US1：T007 到 T014 可同時做 → T015。
- US2：T016 → T017。
- US3：T018 到 T021 可同時做 → T022。
- US4：T023 到 T029 可同時做 → T030、T031 → T032。
- Polish：T033、T034 可同時做 → T035。

## Parallel Examples

```text
Foundational：T002 + T003 + T004 → T005 + T006
US1：T007 + T008 + T009 + T010 + T011 + T012 + T013 + T014 → T015
US2：T016 → T017
US3：T018 + T019 + T020 + T021 → T022
US4：T023 + T024 + T025 + T026 + T027 + T028 + T029 → T030 + T031 → T032
Polish：T033 + T034 → T035
```

## Implementation Strategy

1. **MVP**：Setup、Foundational 與 US1，七支腳本可單獨取用。
2. US2 確認還原。
3. US3 加上整批與選單。
4. US4 完成檢查、實機驗證工具與發佈核對。
5. Polish 之後停止。實機驗證要等管理者完成前置；在那之前不能宣稱支援，也不能發佈。

## Notes

下列事項需要管理者、維護者或 push 才能完成，不列為 task。

**受阻：等管理者完成磁碟擴充、評估版登記並同意（plan.md「實作順序」第 5 步）。完成前 MUST NOT 執行。**

- 安裝 `swtpm`、取得四個 ISO、`windows-image measure` 後把大小與 SHA-256 寫入 `tools/windows-platforms.json` 並註明日期。
- 依 `quickstart.md` 第 3 節建立底層（先 Server 2025），核對 `EditionID`、`InstallationType`、磁碟與網卡。
- 量測各系統「記錄遺失」的預設值並內嵌到腳本，執行 `tools embed`。
- 依 `quickstart.md` 第 4 節執行 `test windows-vm`，產生 36 份紀錄；確認 research.md 的各項「待確認」並寫回。
- 人工確認四個系統的桌面選單、最近使用的文件與 OneDrive 側邊欄。

**需要 push**

- push 後確認 GitHub 的 `check` 與 `windows` 兩個工作通過；`.ps1` 的語法與需要 PowerShell 5.1 的測試到這時才第一次執行。
- 在測試分支放一支語法錯誤的 `.ps1`，確認 `windows` 工作失敗並指出檔案與行號。

**發佈與合併**

- 沒有 Windows 通過紀錄時，任何含 `windows/` 的發佈都會被拒絕，包含只改 Linux 的版本；合併到 `main` 前要考慮這一點。
- 第一次含 Windows 的發佈前以 `release <版本> --dry-run` 確認 check runs 的回應格式；發佈後依 `quickstart.md` 第 6 節核對。
- 下游 `infra` 的取用指令在它自己的 repo 修改。
