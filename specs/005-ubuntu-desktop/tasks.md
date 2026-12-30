# Tasks: Ubuntu 桌面環境與桌面軟體

**Input**: `specs/005-ubuntu-desktop/` 的設計文件

**Prerequisites**: [plan.md](./plan.md)、[spec.md](./spec.md)、[research.md](./research.md)、[data-model.md](./data-model.md)、
[contracts/scripts.md](./contracts/scripts.md)、[contracts/test-cases.md](./contracts/test-cases.md)、[quickstart.md](./quickstart.md)

**Tests**: 包含測試。plan 指定以 `unittest` 驗證函式檔與實測工具、以實測案例驗證腳本；測試與它驗證的程式寫在同一個 task，
改不同程式的 task 才不會改到同一個測試檔。

**Format**: `[ID] [P?] [Story] 說明與檔案路徑`。`[P]` 表示改不同檔案、不依賴尚未完成的工作，相鄰的 `[P]` 可同時執行。

## 共同約定

各 task 都依下列約定，才能分開實作。帶「理由」的項目是產生本清單時的決定。

### 目標端腳本

- 檔頭、嚴格模式、`lib/common.sh` 與驗證腳本依 001 的 `contracts/script-contract.md`；名稱、串接、宣告與供映像建置
  依 `contracts/scripts.md`「腳本與宣告」。每支都宣告 `container system-container vm`。有參數就停止。
- 函式檔不得載入其他函式檔；腳本自己以 `run.sh --fetch` 取得並載入需要的每一個，`lib/system.sh` 在前。
- Ubuntu 的安裝一律經由 `provision_install` 或 `provision_apt_get`。
- 輸出依 `contracts/scripts.md`「輸出」。回報成功前讀回實際狀態；重跑而沒有任何改動時只印「略過：」。
- 不修改 `linux/run.sh` 與既有的 `linux/lib/` 檔案。理由：修改會讓 001 到 004 的紀錄失效。
- 函式名稱固定如下，有改動時一律設 `PROVISION_CHANGED=1`，否則 `0`。理由：函式檔與載入它的腳本可分開實作。
  - `lib/apt-source.sh`：`provision_apt_source_check_key <名稱> <金鑰檔>`、`provision_apt_source_add <名稱>`。
  - `lib/user-settings.sh`：`provision_user_settings_check`（檢查 `PROVISION_RESET_SETTINGS`，改動前呼叫）、
    `provision_user_settings_check_running <程序名稱>...`、
    `provision_user_settings <組名> <寫入函式> <未完成標記或空字串> <相對於家目錄的判斷路徑>...`
    （寫入函式的參數是 `<使用者> <家目錄>`）、`provision_user_write <使用者> <路徑>`（內容由標準輸入）。
  - `lib/desktop-apps.sh`：`provision_desktop_app_version <名稱>`、`provision_desktop_app_download <網址> <檔案> [SHA-256]`、
    `provision_desktop_app_install <名稱>`（固定版本的表）、`provision_desktop_app_replace <準備好的目錄> <目的地>`、
    `provision_desktop_app_menu <檔名>`（內容由標準輸入）。
  - `lib/desktop.sh`：`provision_desktop_check`（檢查並取出帶入值，改動前呼叫）、`provision_desktop_reminder`、
    `provision_desktop_baseline`（一鍵基準與等待網路）、`provision_desktop_packages <lxqt|xfce>`、
    `provision_desktop_system`（系統設定檔）、`provision_desktop_user`、`provision_desktop_input_settings`
    （輸入法的使用者設定）、`provision_desktop_start <工作階段命令>`（選擇桌面、服務、金鑰與讀回）。
  - `lib/desktop-installer.sh`：`provision_desktop_installer_install`（程式、版本檔、選單項目與隱藏的捷徑）。
- `lib/desktop-apps.sh` 的固定版本表每個軟體剛好一行，格式為 `<名稱>|<版本>|<SHA-256>|<網址>`。
  理由：驗證腳本以文字讀取期望的值，前置腳本以 `sed` 改錯校驗碼。

### 實測工具

- `tools/environments/rdp.py` 提供 `missing_tools()` 與
  `login(session, forward_command, user, password, commands, keys, deadline)`；`forward_command` 是一個本機命令列，
  它的標準輸入輸出接到目標的 3389。
- `Session.login` 增加 `keys: list[str] | None = None`；`tools/judge.py` 只在 `via` 是 `rdp` 時傳入。
  理由：其他層與測試替身不必修改，沒有使用 `rdp` 的案例行為不變。

### 案例與實測

- 每支腳本的案例在 `cases/linux/ubuntu/<名稱>.json`，需要前置時另有 `<名稱>.setup.sh`。宣告的每個環境在每個支援的
  系統版本至少一個案例，內容至少涵蓋 `quickstart.md` 第 3 節該腳本的列。
- 預先布置狀態與預期失敗的案例依 `quickstart.md` 第 3 節指定的環境執行。
- 前置腳本自己以套件管理或假的檔案建立狀態。唯一的例外是「由選單開啟」與重開軟體的 VM 案例：以
  `sh "$PROVISION_TEST_SET/run.sh" ubuntu/xfce.sh` 安裝桌面。理由：plan 指定以桌面腳本當前置；XFCE 較小。
  代價是桌面腳本改變時這些紀錄不會失效，桌面本身由它自己的案例驗證。
- 由選單開啟的檢查：`rdp` 登入後以 `gtk-launch <選單項目>` 開啟，確認出現該軟體的視窗。需要 Chromium 的軟體只在 VM
  執行（research.md R12）。
- 腳本的 task 完成前，以 `uv run python -m tools test <環境> --script <路徑>` 實測它宣告的每個環境（系統容器需要時用
  `sg incus-admin -c '<指令>'`）；`--timeout` 依 `quickstart.md` 第 2 節。每個 VM 用 2 GB 記憶體與數 GB 磁碟，
  同時執行的 task 依可用的記憶體與磁碟分批，用完即清除。
  其他同時進行的 task 寫到一半的檔案使 `tools test` 無法讀取時，稍後重試，MUST NOT 修改別人的檔案。
- 實作期間寫出的 `records/` 不 commit，最後由 T030 產生全部紀錄。理由：之後修改函式檔會讓先前的紀錄失效。
- 每個 task 只 commit 自己列出的檔案。`linux/ubuntu/index.tsv`、`docs/scripts.md`、`research.md` 與 `tools/` 只在列出它們的
  task 修改。
- `[P]` 的腳本 task 發現函式檔或 `tools/` 有錯時（包含 VM 記憶體不足、前置腳本安裝桌面時連線中斷）不自行修改，
  回報後由該批結束時修正並重測受影響的腳本。理由：同時執行的 task 不改同一個檔案。

---

## Phase 1: Setup

沿用 001 到 004 的結構與工具，沒有初始化工作。

---

## Phase 2: Foundational

**Purpose**: 保護既有紀錄的測試、實測工具的遠端桌面登入，以及五個函式檔。完成前不開始 User Story。

- [X] T001 [P] 在 `tests/test_scripts.py` 的 `test_repo_records_are_valid` 加入 004 腳本的紀錄（明列名稱，更新筆數與註解），確認 001 到 004 的紀錄仍是有效的通過紀錄（quickstart.md 第 1 節）
- [X] T002 [P] 在 `tools/cases.py` 加上 `via: rdp` 與 `input` 的欄位與規則（contracts/test-cases.md「欄位」；`Login` 以 `keys` 保存 `input`），案例測試寫在 `tests/test_cases.py`，含沒有使用 `rdp` 的案例行為不變
- [X] T003 [P] 新檔 `tools/environments/rdp.py`：虛擬畫面、`127.0.0.1` 隨機連接埠的轉送、以 `/args-from:stdin` 登入、等待桌面主程式與 `fcitx5`、執行 `commands`、送出按鍵、結束工作階段與清除（research.md R12；contracts/test-cases.md「流程」「本機的工具」）。測試寫在新檔 `tests/test_env_rdp.py`：以替身命令驗證步驟順序、密碼不在命令列、失敗時也清除、輸出格式
- [X] T004 [P] 在 `tools/judge.py` 把 `keys` 傳給 `rdp` 登入，只在適用的案例有 `rdp` 時檢查用戶端，缺少時該環境與系統版本是「缺少實測工具」；測試寫在 `tests/test_judge.py`（依賴 T002、T003）
- [X] T005 [P] 在 `tools/environments/__init__.py` 更新 `Session.login` 的介面，在 `tools/environments/system_container.py`（目標內以 Bash 的 `/dev/tcp` 連到 3389）與 `tools/environments/vm.py`（`ssh -W`）接上 `rdp.py`；測試寫在 `tests/test_env_system_container.py`、`tests/test_env_vm.py`（依賴 T003）
- [X] T006 [P] 在 `tools/doctor.py` 缺少 `xfreerdp3`、`Xvfb`、`xdotool` 時只提示；測試寫在 `tests/test_doctor.py`（依賴 T003）
- [X] T007 以用完即丟的系統容器與 VM（直接用套件管理安裝 xrdp 與 XFCE、fcitx5 注音）實際跑一次 `tools/environments/rdp.py` 的登入與輸入「你好」，修正 `tools/environments/rdp.py`、`tools/environments/system_container.py`、`tools/environments/vm.py`，把結果記在 `specs/005-ubuntu-desktop/research.md`「仍待確認的項目」（依賴 T002 到 T005）
- [X] T008 [P] 新檔 `linux/lib/apt-source.sh`：第三方套件庫的表、指紋比對、重複來源的檢查、寫入與失敗還原（research.md R7；`data-model.md`「第三方套件庫」的表與兩項規則）。測試寫在新檔 `tests/test_apt_source_lib.py`：四把金鑰指紋不符、多一把主金鑰、其他檔案已有同一套件庫（含 `chrome-stable` 網址）時停止且沒有改動
- [X] T009 [P] 新檔 `linux/lib/user-settings.sh`：找出 `/home` 的使用者，放入、略過或重設預設設定（`data-model.md`「使用者的預設設定」的對象、狀態圖與 帶入的值.PROVISION_RESET_SETTINGS；FR-016）。測試寫在新檔 `tests/test_user_settings_lib.py`：已有設定不變、重設前警告、軟體執行中時停止、未完成標記存在時繼續
- [X] T010 [P] 新檔 `linux/lib/desktop-apps.sh`：固定版本的表、下載比對、同一檔案系統內取代與失敗還原、選單項目（research.md R9、R10；`data-model.md`「固定版本的軟體」的表與狀態圖；FR-017、FR-019）。自行量測 `lxgw-wenkai-tc` 的校驗碼確認表內的值。測試寫在新檔 `tests/test_desktop_apps_lib.py`：表的格式、校驗碼不符時原有的不變、取代後沒有備份或暫存檔
- [X] T011 [P] 新檔 `linux/lib/desktop.sh`：帶入值檢查、一鍵基準與等待網路、套件、系統設定檔、遠端桌面使用者、預設密碼提醒（含圖形提醒）、輸入法設定、服務與金鑰（research.md R3 到 R5、R13、R14；`data-model.md` 帶入的值.PROVISION_RDP_USER、帶入的值.PROVISION_RDP_PASSWORD，以及「桌面套件」「執行環境」「遠端桌面使用者」「目標機器上的檔案」；FR-002、FR-004、FR-005）。測試寫在新檔 `tests/test_desktop_lib.py`：不合規則的值在改動前停止、密碼不傳給不需要的命令、套件清單與 data-model 相同
- [X] T012 [P] 新檔 `linux/lib/desktop-installer.sh`：內嵌的 `provision-installer`、版本檔、選單項目與四個隱藏的捷徑（research.md R6；contracts/scripts.md「勾選安裝器」；`data-model.md`「勾選安裝器」的兩個表與流程、「確定的清單」隱藏的捷徑；FR-006 到 FR-010）。測試寫在新檔 `tests/test_desktop_installer.py`：以替身的 `zenity` 與 `sudo` 執行，清單沒有 `demo-`、中間一項失敗時後面仍執行、三種結果與結束碼、沒有 sudo 權限、無法連網、隱藏清單與 spec 逐項相同

**Checkpoint**: `uv run python -m unittest discover -s tests -t .` 與 `uv run python -m tools check` 通過，遠端桌面登入在系統容器與 VM 實際可用。

---

## Phase 3: User Story 1 - 建立可遠端登入的桌面 (Priority: P1) 🎯 MVP

**Goal**: 可安裝 LXQt 或 XFCE，以遠端桌面登入後輸入注音並顯示中文。

**Independent Test**: 每個支援的 Ubuntu 版本安裝其中一種桌面，以遠端桌面登入、輸入「你好」，核對使用者與提醒。

- [X] T013 [P] [US1] LXQt（US1-1 到 US1-8、US3-4、US3-9；FR-001 到 FR-005）：`linux/ubuntu/lxqt.sh`、`linux/ubuntu/lxqt.verify.sh`、`cases/linux/ubuntu/lxqt.json`、`cases/linux/ubuntu/lxqt.setup.sh`；使用 `linux/lib/desktop.sh`、`linux/lib/desktop-installer.sh`、`linux/lib/user-settings.sh`（另載入 `lib/account.sh`）；標 `image-build yes`；預設設定依 `data-model.md`「使用者的預設設定」LXQt 與輸入法兩列；順序依 contracts/scripts.md「桌面腳本的順序」；案例含圖形提醒顯示、四個捷徑沒有出現、安裝器可從選單開啟且標題有版本
- [X] T014 [P] [US1] XFCE（US1-1 到 US1-7、US3-4、US3-9；FR-001 到 FR-005）：`linux/ubuntu/xfce.sh`、`linux/ubuntu/xfce.verify.sh`、`cases/linux/ubuntu/xfce.json`、`cases/linux/ubuntu/xfce.setup.sh`；使用 `linux/lib/desktop.sh`、`linux/lib/apt-source.sh`、`linux/lib/user-settings.sh`（另載入 `lib/account.sh`）；標 `image-build yes`；Firefox 依 research.md R7 寫入 `/etc/apt/preferences.d/provision-mozilla`；預設設定依 `data-model.md`「使用者的預設設定」XFCE 與輸入法兩列；主機已有另一種桌面時依 contracts/scripts.md「輸出」說明
- [X] T015 [US1] 執行 `uv run python -m tools index` 更新 `linux/ubuntu/index.tsv`、`docs/scripts.md`，修正 T013、T014 回報的函式檔或 `tools/` 問題並重測，把圖形提醒、隱藏捷徑、VM 記憶體等原本待確認的實測結果記在 `specs/005-ubuntu-desktop/research.md`

**Checkpoint**: `lxqt`、`xfce` 的案例在三層全部通過。

---

## Phase 4: User Story 2 - 從桌面勾選要安裝的項目 (Priority: P2)

**Goal**: LXQt 使用者從選單開啟安裝器，勾選多項一次執行並看到每項結果。

**Independent Test**: 指定與沒有指定版本各開啟一次；勾選三項且第二項失敗，核對結果清單。

- [X] T016 [US2] 在 `cases/linux/ubuntu/lxqt.json`、`cases/linux/ubuntu/lxqt.setup.sh`、`linux/ubuntu/lxqt.verify.sh` 加入系統容器案例：以本機的假發佈測試指定版本與自動選、清單沒有示範腳本、勾選三項且第二項失敗、沒有 sudo 權限（US2-1 到 US2-4；SC-003；依賴 T013），未通過時修正 `linux/lib/desktop-installer.sh`、`linux/ubuntu/lxqt.sh`

**Checkpoint**: `lxqt` 的全部案例通過。

---

## Phase 5: User Story 3 - 安裝桌面軟體且保留個人設定 (Priority: P2)

**Goal**: 可逐一安裝九個桌面軟體並從選單開啟；已有個人設定的使用者不受影響。

**Independent Test**: 一個已有瀏覽器與編輯器設定的使用者和一個新使用者，安裝後重跑並比對兩者的設定。

桌面自己的設定（US3-4、US3-9）在 T013、T014。下列 task 改不同檔案，每支都含由選單開啟的 VM 案例（US3-1、SC-005）。

- [X] T017 [P] [US3] Chrome（research.md R7、R8；US3-2 到 US3-7、SC-004；FR-011、FR-012）：`linux/ubuntu/chrome.sh`、`linux/ubuntu/chrome.verify.sh`、`cases/linux/ubuntu/chrome.json`、`cases/linux/ubuntu/chrome.setup.sh`；使用 `linux/lib/apt-source.sh`、`linux/lib/user-settings.sh`；原則與擴充功能依 `data-model.md`「確定的清單」，帶入值依 帶入的值.PROVISION_CHROME_IGNORE_CERT_ERRORS、帶入的值.PROVISION_RESET_SETTINGS；驗證 `sources.list.d` 沒有其他檔案指向同一上游；新檔 `tests/test_chrome_lists.py` 比對腳本的清單與 spec 相同
- [X] T018 [P] [US3] VS Code（research.md R7、R10；US3-2 到 US3-4、US3-7、US3-10、US3-11；FR-013）：`linux/ubuntu/vscode.sh`、`linux/ubuntu/vscode.verify.sh`、`cases/linux/ubuntu/vscode.json`、`cases/linux/ubuntu/vscode.setup.sh`；使用 `linux/lib/apt-source.sh`、`linux/lib/user-settings.sh`、`linux/lib/desktop-apps.sh`；擴充功能依 `data-model.md`「確定的清單」，設定依「使用者的預設設定」VS Code 列與它下方兩項規則，帶入值依 帶入的值.PROVISION_RESET_SETTINGS；新檔 `tests/test_vscode_lists.py` 比對腳本的清單與 spec 相同
- [X] T019 [P] [US3] Lens（research.md R7、R9；FR-014、FR-018）：`linux/ubuntu/lens.sh`、`linux/ubuntu/lens.verify.sh`、`cases/linux/ubuntu/lens.json`、`cases/linux/ubuntu/lens.setup.sh`；使用 `linux/lib/apt-source.sh`；含指紋被改掉（預期失敗）且來源不變
- [X] T020 [P] [US3] IntelliJ IDEA（research.md R9；US3-10、US3-11；FR-014、FR-017、FR-019）：`linux/ubuntu/intellij-idea.sh`、`linux/ubuntu/intellij-idea.verify.sh`、`cases/linux/ubuntu/intellij-idea.json`、`cases/linux/ubuntu/intellij-idea.setup.sh`；使用 `linux/lib/desktop-apps.sh`；版本與位置依 `data-model.md`「固定版本的軟體」intellij-idea 列，目前版本讀 `product-info.json`
- [X] T021 [P] [US3] GitKraken（research.md R9；FR-014、FR-018）：`linux/ubuntu/gitkraken.sh`、`linux/ubuntu/gitkraken.verify.sh`、`cases/linux/ubuntu/gitkraken.json`、`cases/linux/ubuntu/gitkraken.setup.sh`；使用 `linux/lib/desktop-apps.sh`；由轉址網址取得版本，無法確認版本時停止，輸出寫明實際版本
- [X] T022 [P] [US3] Postman（research.md R9；FR-014、FR-018）：`linux/ubuntu/postman.sh`、`linux/ubuntu/postman.verify.sh`、`cases/linux/ubuntu/postman.json`、`cases/linux/ubuntu/postman.setup.sh`；使用 `linux/lib/desktop-apps.sh`；由版本 API 取得版本，安裝位置與選單項目依 `data-model.md`「目標機器上的檔案」，輸出寫明實際版本
- [X] T023 [P] [US3] LibreOffice（research.md R11；US3-8；FR-015）：`linux/ubuntu/libreoffice.sh`、`linux/ubuntu/libreoffice.verify.sh`、`cases/linux/ubuntu/libreoffice.json`、`cases/linux/ubuntu/libreoffice.setup.sh`；兩層案例以遠端桌面開啟確認介面是 zh-TW、說明套件已安裝
- [X] T024 [P] [US3] gpicview（research.md R11；FR-014）：`linux/ubuntu/gpicview.sh`、`linux/ubuntu/gpicview.verify.sh`、`cases/linux/ubuntu/gpicview.json`、`cases/linux/ubuntu/gpicview.setup.sh`
- [X] T025 [P] [US3] VLC（research.md R11；FR-014）：`linux/ubuntu/vlc.sh`、`linux/ubuntu/vlc.verify.sh`、`cases/linux/ubuntu/vlc.json`、`cases/linux/ubuntu/vlc.setup.sh`
- [X] T026 [US3] 執行 `uv run python -m tools index` 更新 `linux/ubuntu/index.tsv`、`docs/scripts.md`，修正 T017 到 T025 回報的函式檔或 `tools/` 問題並重測，把原本待確認的實測結果記在 `specs/005-ubuntu-desktop/research.md`

**Checkpoint**: 九支桌面軟體的案例全部通過。

---

## Phase 6: Polish & Cross-Cutting Concerns

- [X] T027 [P] 在 `docs/download-exceptions.md` 加入 `data-model.md`「例外清單」的六項（US3-12、FR-018、原則 IX）
- [X] T028 [P] 在 `README.md` 加上桌面腳本的用法、帶入密碼的方式、映像建置與 `contracts/scripts.md`「使用上的限制」
- [X] T029 依 `quickstart.md` 第 1 節執行單元測試、`check`、`selftest`，修正 `linux/`、`cases/`、`tests/`、`tools/` 未通過的項目；索引過期時重新產生 `linux/ubuntu/index.tsv`、`docs/scripts.md`
- [X] T030 依 `quickstart.md` 第 5 節執行 `uv run python -m tools verify --timeout 3600`（可用 `test --script` 分批）與 `affected`，修正失敗的項目後重測，確認 001 到 004 的紀錄沒有失效，commit `records/linux/ubuntu/` 中由工具產生的紀錄（MUST NOT 手動修改）

---

## Dependencies & Execution Order

- Phase 2 → US1 → US2 → US3 → Polish。US3 只依賴 US1，與 US2 沒有相依；依序做是為了分批使用 VM。
- Foundational：T001、T002、T003 可同時做 → T004、T005、T006 → T007。T008 到 T012 不依賴實測工具，可與它們同時做。
- US1：T013 依賴 T007、T009、T011、T012；T014 依賴 T007、T008、T009、T011。兩者可同時做 → T015。
- US2：T016 依賴 T015。
- US3：T017 到 T025 可同時做（依記憶體與磁碟分批）→ T026。T017 依賴 T008、T009；T018 依賴 T008 到 T010；
  T019 依賴 T008；T020 到 T022 依賴 T010。全部依賴 T014（VM 案例的前置）。
- Polish：T027、T028 可同時做 → T029 → T030。

## Parallel Examples

```text
Foundational：T001 + T002 + T003 + T008 + T009 + T010 + T011 + T012 → T004 + T005 + T006 → T007
US1：T013 + T014 → T015
US2：T016
US3：T017 + T018 + T019 + T020 + T021 + T022 + T023 + T024 + T025 → T026
Polish：T027 + T028 → T029 → T030
```

## Implementation Strategy

1. **MVP**：Foundational 與 US1，可遠端登入的桌面可單獨使用，含 `images` 需要的兩支腳本。
2. 以 US2 的案例確認勾選安裝器。
3. 加入 US3 的桌面軟體，每一支可單獨交付。
4. 最後做 Polish，產生全部紀錄。

## Notes

下列事項需要維護者或 push 才能完成，不列為 task：

- 依 `quickstart.md` 第 4 節以自己的遠端桌面用戶端登入一台 VM，人工確認中文、Ctrl+Space、選單與安裝器視窗。
- 在實體機確認（沒有實測環境）。
- push 後在 GitHub Actions 確認離線檢查、自我檢查與單元測試通過。
- 合併到 `main` 後執行 `release <版本> --dry-run` 核對，再決定是否發佈。
- 下游 `images`、`infra` 改用新的腳本名稱，使用桌面的映像在第一次啟動時執行 `provision-desktop-keys`。

實測需要的 `xfreerdp3`、`Xvfb` 與 `xdotool` 在產生本清單時（2026-12-30）已在維護者的機器上，plan.md 與 research.md 寫的
「尚未安裝」已不成立。
