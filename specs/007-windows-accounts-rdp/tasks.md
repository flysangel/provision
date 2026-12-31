# Tasks: Windows 帳號、遠端桌面與登入設定

**Input**: `specs/007-windows-accounts-rdp/` 的設計文件

**Prerequisites**: [plan.md](./plan.md)、[spec.md](./spec.md)、[research.md](./research.md)、[data-model.md](./data-model.md)、
[contracts/scripts.md](./contracts/scripts.md)、[contracts/tools-cli.md](./contracts/tools-cli.md)、
[contracts/test-cases.md](./contracts/test-cases.md)、[quickstart.md](./quickstart.md)

**Tests**: 包含測試。plan 指定以 `unittest` 驗證維護工具（假的工作階段），quickstart 指定需要 PowerShell 5.1 的測試。
測試與它驗證的程式寫在同一個 task，改不同程式的 task 才不會改到同一個測試檔（沿用 006）。

**Format**: `[ID] [P?] [Story] 說明與檔案路徑`。`[P]` 表示改不同檔案、不依賴尚未完成的工作，相鄰的 `[P]` 可同時執行。

## 共同約定

各 task 都依下列約定，才能分開實作。帶「理由」的項目是產生本清單時的決定。

### 目標端腳本

- 檔頭、編碼（UTF-8 with BOM、LF）、`param`、嚴格模式與原值記錄流程沿用 006；函式依 `windows/lib/common.ps1` 檔內註解使用。
  MUST NOT 修改 `windows/lib/common.ps1`（research.md R2）。
- 腳本的 task 只寫 `common begin`／`common end`（以及需要時的 `remote-desktop begin`／`end`）標記，區段保持空白，
  不執行 `tools embed`；由該階段的收尾 task 寫入。理由：`embed` 改全部腳本，同時執行的 task 會互相覆蓋。
- `windows/flags.json` 與 `windows/menu.json` 只由各階段的收尾 task 修改。理由：同上。
- 放到目標機器的小程式是腳本內的字串，寫出時帶 BOM（research.md plan-input 第 4 項）。
- `tools/windows_check.py` 只比對文字：腳本的註解與字串也 MUST NOT 出現禁止的寫法（例如單獨的 `shutdown`、`-Restart`、
  `RCM\GracePeriod`、`takeown`、`Set-MpPreference`、`Add-MpPreference`）。
- 尚未在 VM 量測的行為依 [research.md](./research.md) 的「待實測」處理：不寫成事實（原則 II）。

### 實測工具的介面

`tools/windows_judge.py` 只透過下列介面使用環境，`tools/environments/windows_vm.py` 實作它；理由：兩者可分開實作並用假的工作階段測試。
006 原有的方法不變，只增加：

- `Session.run(path, args, via="serial", environment=None)`：`environment` 併入傳給 VM 的環境變數。
  judge 只在內容非空時傳入這個參數，`tools/selftest.py` 的假工作階段因此不必修改。
- `Session.test_password: str`：這台 VM 的隨機測試密碼。
- `Session.connect(logins: list[tuple[str, str]])`：以（帳號, 密碼）同時啟動用戶端並保持連線；第一次呼叫前先登出本機桌面。
- `Session.remote_sessions() -> list[tuple[str, bool]]`：VM 內的遠端工作階段（帳號, 是否使用中）。
- `Session.disconnect()`：結束全部用戶端並等遠端工作階段登出；`reboot()` 與 `close()` 也先結束用戶端。
- `Session.ssh_login(user: str) -> str`：以有終端機的 SSH 登入再離開，回傳輸出。

`connect` 的 `expect` 判定與秒數在 `windows_judge.py`（contracts/test-cases.md），工作階段一次都沒有出現時原因是
`遠端桌面登入失敗`，出現了但條件不成立時是 `同時連線的結果不符`。

### VM

- 一次只執行一台 VM（plan.md「風險」的磁碟與記憶體），使用 VM 的 task 都不標 `[P]`。
- 實測可能超過單一命令的時限：以背景執行並等它結束，依腳本分次執行。
- `records/windows/` 只由 `tools test windows-vm` 寫入，不手寫。測試密碼 MUST NOT 出現在任何檔案。
- 停止條件依 plan.md「風險與實作時要確認的事」：做不到時停止並回報維護者，MUST NOT 改寫 spec、加入防毒排除清單、
  繞過授權或宣稱支援。

### 其他

- 不修改 `linux/`、`cases/linux/`、`records/linux/`，以及其他 spec 的目錄。
- 每個 task 只 commit 自己列出的檔案。

---

## Phase 1: Setup

沒有工作：沿用 006 的目錄、工具與相依套件，沒有新的套件要安裝（plan.md「Technical Context」）。

---

## Phase 2: Foundational

**Purpose**: 全部 User Story 共用的維護工具、共用區段與會影響設計的實測。完成前不開始 User Story。

- [X] T001 在 `tools/windows_scripts.py`：`ITEMS` 依 `data-model.md`「設定項目」的順序加入五項；`ENTRIES` 加入 `remote-desktop-status`；新增各新項目適用系統的常數（`data-model.md` 設定項目.適用的系統）；`embed` 依 `contracts/scripts.md`「撰寫腳本的約定」把 `windows/lib/remote-desktop.ps1` 寫入有 `# provision:remote-desktop` 標記的腳本；內容指紋納入 `steps` 使用的 `cases/windows/<項目>.<案例>.<名稱>.ps1`，`remote-desktop-status` 只看自己的檔案，`provision`、`menu` 的算法不變。測試寫在 `tests/test_windows_scripts.py`，並確認 006 七個項目的指紋不變、`tests/test_windows_set_refresh.py` 仍通過
- [X] T002 [P] 在 `tools/records.py` 加入原因 `遠端桌面登入失敗`、`同時連線的結果不符`、`登入提醒不符`；在 `tools/doctor.py` 缺少遠端桌面用戶端（`xfreerdp3`、`Xvfb`）時說明它也用於 Windows 實測（contracts/tools-cli.md）。測試寫在 `tests/test_records.py`、`tests/test_doctor.py`
- [X] T003 [P] 新檔 `windows/lib/remote-desktop.ps1`：開啟遠端桌面與防火牆規則 `provision-rdp-<項目>`、群組原則禁止時停止、還原只刪自己的規則（research.md R5；`data-model.md`「各項目的預期狀態」的「遠端桌面已開啟」）；讀取 TermWrap 與工作階段主機的狀態；`data-model.md`「TermWrap 的固定值」的網址、大小與雜湊。函式以註解寫明介面
- [X] T004 [P] 在 `tools/environments/rdp.py` 開放用戶端與虛擬畫面的啟動部分供 `windows_vm.py` 使用（research.md R11），005 的行為不變；密碼仍只由標準輸入傳入。測試寫在 `tests/test_env_rdp.py`
- [X] T005 [P] 在 `tools/environments/windows/control.ps1` 加入動作：列舉遠端工作階段（以 `Add-Type` 呼叫 WTS API，輸出一行 JSON，不解析會隨語言改變的文字）、登出遠端工作階段、登出本機桌面
- [X] T006 在 `tools/windows_cases.py` 依 `contracts/test-cases.md` 加入 `steps` 流程（每個動作、`expect`、帳號的 `password: default`）與 `environment` 欄位；`cases` 檢查改為新項目「適用的系統至少一個 `roundtrip`，不適用的系統至少一個 `script`」。測試寫在 `tests/test_windows_cases.py`，涵蓋每個格式錯誤與案例檔含密碼（依賴 T001）
- [X] T007 [P] 在 `tools/windows_check.py` 依 `contracts/tools-cli.md`「check」更新 `windows-common`（第二個區段）、`windows-items`（12 個項目、3 個入口、`data-model.md` 設定項目.旗標、適用系統、`accounts`→`termwrap`→`rds-host` 順序）與 `windows-forbidden`。測試寫在 `tests/test_windows_check.py`（依賴 T001）
- [X] T008 [P] 在 `tools/windows_judge.py` 依「實測工具的介面」與 `contracts/test-cases.md` 執行 `steps` 流程與 `environment`，`build_stage` 納入 `steps` 的 `.ps1`，詳情印出前遮蔽測試密碼。測試寫在 `tests/test_windows_judge.py`，以假的工作階段與假時鐘涵蓋每個動作、三種 `expect` 與每個失敗原因（依賴 T002、T006）
- [X] T009 [P] 在 `tools/environments/windows_vm.py` 實作「實測工具的介面」：多轉送一個只聽 `127.0.0.1` 的隨機埠到 3389、每台 VM 的隨機測試密碼（MUST NOT 出現在命令列與輸出）、`connect`／`remote_sessions`／`disconnect`／`ssh_login`、缺少 `xfreerdp3` 或 `Xvfb` 時的結果。測試寫在 `tests/test_env_windows_vm.py`（依賴 T004、T005）
- [X] T010 在 VM 以最小的探測腳本確認 TermWrap（`windows-10-22h2`、`windows-11-24h2`，Defender 預設開啟）：能載入且不被攔截、只重新啟動服務即生效、系統管理員能讀取服務記憶體並比對到 `data-model.md`「TermWrap 的固定值」的位元組、兩個帳號能同時連線。探測腳本放在 repo 之外的新目錄；結果寫回 `specs/007-windows-accounts-rdp/research.md` R8。任一項做不到且 R8 沒有備案時停止並回報（依賴 T009）
- [X] T011 在 VM 確認工作階段主機（`windows-server-2022`、`windows-server-2025`，沒有網域）：只裝 `RDS-RD-Server` 重開機後三個帳號能同時連線、4 GiB 記憶體是否足夠、由 `TerminalServer.admx` 核對 `LicenseServers` 的值名稱與型別；寫回 `specs/007-windows-accounts-rdp/research.md` R9。三人不能連線時停止並回報（依賴 T009）
- [X] T012 在四個系統的 VM 確認登入相關行為：三項登入設定由 Active Setup 套用後的效果（縮圖以截圖確認，依 research.md R6 的順序試備案）、機器層級 `NoClose` 是否有效（R7）、重新連線時的提醒工作是否在正確的工作階段、`SSH_TTY`、以 `exit` 結束時外層 `finally` 是否執行（R4），以及各新項目「記錄遺失時的預設值」所需的原始值；寫回 `specs/007-windows-accounts-rdp/research.md`，預設值另寫入同檔供腳本內嵌（依賴 T009）

**Checkpoint**: `uv run python -m unittest discover -s tests -t .`、`uv run python -m tools check` 與 `selftest` 通過；會影響設計的事都有實測結果。

---

## Phase 3: User Story 1 - 建立可遠端登入的帳號 (Priority: P1) 🎯 MVP

**Goal**: 依清單建立可遠端桌面登入的帳號，使用公開預設密碼時持續提醒，可還原。

**Independent Test**: 帶入密碼、不帶密碼、自訂清單、改過密碼後重跑四種情況執行，以遠端桌面登入核對能否登入與是否提醒。

- [X] T013 [P] [US1] 帳號項目（research.md R3、R4、R5；FR-001 到 FR-005）：新檔 `windows/accounts.ps1`、`windows/accounts.verify.ps1`、`tests/test_windows_accounts.py`。清單依 `data-model.md` 帳號清單.name 與 帳號清單.groups；狀態轉換依 `data-model.md`「帳號的狀態」；密碼狀態依 `data-model.md` 密碼狀態.`Checked`、密碼狀態.`IsDefault`、密碼狀態.`PasswordChecked`、密碼狀態.`PasswordIsDefault` 與其判斷順序；含提醒的排程工作、`password-reminder.ps1`／`.cmd`、`AutoRun`、`PROVISION_NOTICE_FILE` 與單獨執行時的結尾提醒、`contracts/scripts.md`「停止的條件」。需要 PowerShell 5.1 的測試涵蓋清單解析、密碼狀態判斷順序與結束時仍印出提醒，在 Linux 標為 skip
- [X] T014 [P] [US1] 帳號的案例（contracts/test-cases.md「必要的案例」的 `accounts` 六列，含 `roundtrip`）：新檔 `cases/windows/accounts.json` 與它使用的 `cases/windows/accounts.*.ps1`；驗證腳本與 `run` 腳本 MUST NOT 輸出密碼、密碼變更時間或工作階段編號
- [X] T015 [P] [US1] 在 `windows/provision.ps1` 設定 `PROVISION_NOTICE_FILE`，在全部結果與錯誤之後印出提醒，有項目失敗時也一樣（research.md R4；contracts/scripts.md「結尾的提醒」）。測試寫在 `tests/test_windows_provision.py`
- [X] T016 [US1] 收尾：在 `windows/flags.json`、`windows/menu.json` 加入 `accounts`，執行 `uv run python -m tools embed` 寫入 `windows/*.ps1`，修正 `check` 與單元測試的問題（依賴 T013 到 T015）
- [ ] T017 [US1] 執行 `uv run python -m tools test windows-vm --script windows/accounts.ps1`，修正 `windows/accounts.ps1`、`windows/accounts.verify.ps1`、`cases/windows/accounts*` 直到四個系統通過，commit `records/windows/accounts/`（SC-001 到 SC-004；依賴 T016）

**Checkpoint**: `accounts` 可單獨套用與還原，四個系統有通過紀錄。

---

## Phase 4: User Story 2 - 登入時套用使用者設定 (Priority: P2)

**Goal**: 每個使用者第一次登入時套用一次介面設定，之後保留自己的修改。

**Independent Test**: 兩個帳號先後登入核對設定，其中一個改掉後再登入；再建立新帳號並登入。

- [ ] T018 [P] [US2] 登入設定項目（research.md R6；FR-006 到 FR-008）：新檔 `windows/logon-settings.ps1`、`windows/logon-settings.verify.ps1`。識別字、登錄值與固定 GUID 依 `data-model.md`「登入設定」（縮圖的做法用 T012 的結果）；`PROVISION_LOGON_SETTINGS` 依 `contracts/scripts.md`；目標機器的小程式在 SYSTEM 下以 1 結束
- [ ] T019 [P] [US2] 登入設定的案例（contracts/test-cases.md「必要的案例」的 `logon-settings` 兩列與 `roundtrip`）：新檔 `cases/windows/logon-settings.json` 與 `cases/windows/logon-settings.*.ps1`；登入的帳號由 `prepare` 步驟以 `windows/accounts.ps1` 建立，讀回該使用者已載入的登錄
- [ ] T020 [US2] 收尾：在 `windows/flags.json`、`windows/menu.json` 加入 `logon-settings`（排在 `accounts` 之前），執行 `tools embed`，修正 `check` 的問題（依賴 T018、T019）
- [ ] T021 [US2] 執行 `uv run python -m tools test windows-vm --script windows/logon-settings.ps1`，修正 `windows/logon-settings*`、`cases/windows/logon-settings*` 直到四個系統通過，commit `records/windows/logon-settings/`（FR-017；依賴 T020）

**Checkpoint**: `accounts` 與 `logon-settings` 各自可用。

---

## Phase 5: User Story 3 - 多人同時使用遠端桌面 (Priority: P3)

**Goal**: 明確開啟後，用戶端以 TermWrap、Server 以工作階段主機讓多人同時連線；兩者預設關閉，可檢查與還原。

**Independent Test**: 用戶端兩個、Server 三個帳號同時連線，還原後回到原狀；沒有確認風險、校驗碼不符、不支援與不適用時沒有改動。

- [ ] T022 [P] [US3] TermWrap 項目（research.md R8；FR-009 到 FR-012）：新檔 `windows/termwrap.ps1`、`windows/termwrap.verify.ps1`。下載與雜湊依 `data-model.md`「TermWrap 的固定值」，生效的三個條件依 research.md R8；`PROVISION_TERMWRAP_ACCEPT_RISK`、檢查順序與結束碼依 `contracts/scripts.md`；切換服務由一次性的 SYSTEM 工作執行，失敗時設回且狀態為 `restored`（`data-model.md`「各項目的預期狀態」）
- [ ] T023 [P] [US3] TermWrap 的案例（contracts/test-cases.md「必要的案例」的 `termwrap` 五列與 `roundtrip`，模擬的案例以 `simulated-` 開頭並寫明不是真的）：新檔 `cases/windows/termwrap.json` 與 `cases/windows/termwrap.*.ps1`；需要確認風險的案例以 `environment` 帶入
- [ ] T024 [P] [US3] 工作階段主機項目（research.md R9；FR-018 到 FR-020）：新檔 `windows/rds-host.ps1`、`windows/rds-host.verify.ps1`，檔頭 `reboot` 是 `yes`（`data-model.md` 設定項目.重開機）。環境變數依 `contracts/scripts.md`，用戶端在改動前以 3 結束；寬限期提醒寫入 `PROVISION_NOTICE_FILE`，單獨執行時在結尾印出
- [ ] T025 [P] [US3] 工作階段主機的案例（contracts/test-cases.md「必要的案例」的 `rds-host` 五列與 `roundtrip`）：新檔 `cases/windows/rds-host.json` 與 `cases/windows/rds-host.*.ps1`
- [ ] T026 [P] [US3] 狀態檢查入口（contracts/scripts.md「remote-desktop-status.ps1」；FR-013、US3-18）：新檔 `windows/remote-desktop-status.ps1`、`windows/remote-desktop-status.verify.ps1`、`cases/windows/remote-desktop-status.json` 與 `cases/windows/remote-desktop-status.*.setup.ps1`（兩種系統各有沒有安裝、已安裝的案例，用戶端另有檔案遺失；前後狀態不變）
- [ ] T027 [P] [US3] 在 `windows/menu.ps1` 勾選 `termwrap` 套用時顯示授權風險與確認方塊，依 `contracts/scripts.md`「選單」產生指令；不加密碼欄位，只說明環境變數（FR-011、US3-4）
- [ ] T028 [US3] 收尾：在 `windows/flags.json`（`termwrap`、`rds-host` 是 `false`）、`windows/menu.json`（適用系統依 `data-model.md` 設定項目.適用的系統）加入兩項，執行 `tools embed`，修正 `check` 與單元測試的問題（依賴 T022 到 T027）
- [ ] T029 [US3] 依序執行 `uv run python -m tools test windows-vm --script windows/termwrap.ps1` 與 `windows/rds-host.ps1`、`windows/remote-desktop-status.ps1`，修正這三項的腳本與案例直到四個系統通過，commit `records/windows/termwrap/`、`records/windows/rds-host/`、`records/windows/remote-desktop-status/`（SC-005 到 SC-007；依賴 T028）

**Checkpoint**: 兩種系統的多人連線、拒絕與還原都有通過紀錄。

---

## Phase 6: User Story 4 - 隱藏關機選項 (Priority: P3)

**Goal**: 隱藏全部工作階段的開始功能表與安全性畫面電源選項，可還原。

**Independent Test**: 套用後以遠端桌面登入檢查，還原後再檢查一次。

- [ ] T030 [US4] 關機選項項目（research.md R7，做法用 T012 的結果；FR-014）：新檔 `windows/hide-shutdown.ps1`、`windows/hide-shutdown.verify.ps1`、`cases/windows/hide-shutdown.json` 與 `cases/windows/hide-shutdown.*.ps1`（`roundtrip` 與遠端登入後讀回政策的 `steps`）
- [ ] T031 [US4] 收尾：在 `windows/flags.json`、`windows/menu.json` 把 `hide-shutdown` 加在 `accounts` 之後、`termwrap` 之前，執行 `tools embed`（依賴 T030）
- [ ] T032 [US4] 執行 `uv run python -m tools test windows-vm --script windows/hide-shutdown.ps1`，修正到四個系統通過，commit `records/windows/hide-shutdown/`（依賴 T031）

**Checkpoint**: 五個項目都可單獨套用與還原。

---

## Phase 7: Polish & Cross-Cutting Concerns

- [ ] T033 [P] 更新整批入口與選單的案例（contracts/test-cases.md 的 `provision`、`menu` 兩列；US1-12、US3-1、FR-003、FR-016）：`cases/windows/provision.json`、`cases/windows/provision.*.setup.ps1`、`windows/provision.verify.ps1`、`cases/windows/menu.json`、`cases/windows/menu.*.setup.ps1`、`windows/menu.verify.ps1`
- [ ] T034 [P] 在 `README.md` 的 Windows 一節寫明五個項目與狀態檢查的用法、環境變數（密碼以 `contracts/scripts.md` 的寫法設定）、TermWrap 的授權風險、防毒可能攔截與 Windows 更新後可能失效、RDS CAL 由使用者取得與 120 天寬限期、預設密碼判斷的限制（research.md R4）與只宣稱實測過的人數（FR-011、FR-020）
- [ ] T035 [P] 執行 `uv run python -m tools index` 更新 `docs/scripts.md`；依 `contracts/tools-cli.md` 核對各項目適用系統與入口的輸出，不符時修正 `tools/index.py` 與 `tests/test_index.py`
- [ ] T036 依 `quickstart.md` 第 1 節執行單元測試、`check`、`selftest`，修正未通過的項目；確認 `linux/`、`windows/lib/common.ps1` 沒有改動、006 七個項目的 28 份紀錄仍有效（依賴 T033 到 T035）
- [ ] T037 執行 `uv run python -m tools test windows-vm --script windows/provision.ps1` 與 `windows/menu.ps1`，修正到四個系統通過，commit `records/windows/provision/`、`records/windows/menu/`（依賴 T036）
- [ ] T038 執行 `uv run python -m tools affected`，重測指紋已改變的 Windows 腳本，直到 `records/windows/` 的 60 份紀錄都是有效的通過紀錄（quickstart.md 第 4、5 節）；把仍待確認的事與實測結果寫回 `specs/007-windows-accounts-rdp/research.md`（依賴 T037）

---

## Dependencies & Execution Order

- Foundational → US1 → US2 → US3 → US4 → Polish。
- US2、US3、US4 的案例用 `accounts.ps1` 建立登入的帳號，所以排在 US1 之後。三者的腳本彼此獨立，
  但收尾 task 都改 `flags.json`、`menu.json` 與執行 `embed`，實測又只能一次一台 VM，所以依優先序進行。
- Foundational：T001 到 T005 中，T002 到 T005 可同時做（T001 先做或同時做，改的檔案不同）→ T006 → T007、T008、T009 → T010 → T011 → T012。
- US1：T013、T014、T015 → T016 → T017。
- US2：T018、T019 → T020 → T021。
- US3：T022 到 T027 → T028 → T029。
- US4：T030 → T031 → T032。
- Polish：T033、T034、T035 → T036 → T037 → T038。

## Parallel Examples

```text
Foundational：T002 + T003 + T004 + T005；之後 T007 + T008 + T009
US1：T013 + T014 + T015
US2：T018 + T019
US3：T022 + T023 + T024 + T025 + T026 + T027
US4：沒有可同時執行的工作（單一項目）
Polish：T033 + T034 + T035
```

## Implementation Strategy

1. **Foundational** 先完成工具，再做 T010 到 T012 的實測；做不到的事在寫正式腳本前就停下（plan.md「實作順序」）。
2. **MVP**：US1，`accounts` 可單獨使用並有四個系統的紀錄。
3. US2、US3、US4 各自加入並實測。
4. Polish 完成整批、文件與全部紀錄的核對。

## Notes

下列事項需要維護者或 push 才能完成，不列為 task。

- 由人確認一次（contracts/test-cases.md「由人確認一次」），四個系統各一次，結果寫回 `research.md`：登入提醒的視窗、
  工作列沒有縮圖、開始功能表與 Ctrl+Alt+Del 畫面沒有電源選項；用戶端的 Defender 安裝結果；Server 登入後沒有預期外的授權提示；
  選單中確認與不確認風險的操作。
- 推送由維護者決定。推送後確認 GitHub 的 `check` 與 `windows` 工作成功；需要 PowerShell 5.1 的測試只在那裡執行，
  在那之前 MUST NOT 寫成已驗證。
- CI 通過後執行 `uv run python -m tools release <版本> --dry-run`（quickstart.md 第 5 節），發佈由維護者決定。
- 底層的評估期限過期時，依 006 quickstart 第 3 節重建。
