# Tasks: Linux 系統設定

**Input**: `specs/002-linux-system-settings/` 的設計文件

**Prerequisites**: [plan.md](./plan.md)、[spec.md](./spec.md)、[research.md](./research.md)、[data-model.md](./data-model.md)、
[contracts/scripts.md](./contracts/scripts.md)、[contracts/test-cases.md](./contracts/test-cases.md)、[quickstart.md](./quickstart.md)

**Tests**: 包含測試。plan 指定以 `unittest` 驗證維護工具、以實測案例驗證腳本；測試與它驗證的程式寫在同一個 task，
改不同程式的 task 才不會改到同一個測試檔。

**Format**: `[ID] [P?] [Story] 說明與檔案路徑`。`[P]` 表示改不同檔案、不依賴尚未完成的工作，相鄰的 `[P]` 可同時執行。

## 共同約定

各 task 都依下列約定，才能分開實作。帶「理由」的項目是產生本清單時的決定。

### 維護工具

- 只用 Python 標準函式庫；讀取 repo 內容的函式都接受專案根目錄參數。
- `tools/cases.py` 提供 `load(root, path) -> list[Case]`（`path` 是 `ubuntu/ssh.sh` 這種識別字；沒有案例檔時為空清單，
  內容無效時丟出 `ScriptError`）與 `problems(root, scripts) -> list[Problem]`。`Case` 與 `Login` 是 dataclass，
  欄位名稱同 `contracts/test-cases.md`。
- `tools/environments/__init__.py` 的 `Session` 增加下列方法。理由：`judge.py` 與三個層可同時實作。
  - `put(name, data: bytes, deadline)`：以標準輸入寫入 `<base>/<name>`，目錄與檔案只有 root 可讀（基底類別用
    `run` 以外的標準輸入通道實作，各層覆寫）。
  - `run_script(command, env, deadline)`：執行受測腳本；預設等於 `run`，VM 層改為背景執行並重新連線取結果。
  - `reboot(deadline)`：重開機並等到可執行命令與網路就緒；失敗丟出 `RebootFailed`。
  - `login(user, via, password, commands, deadline) -> CompletedProcess`：`via` 是 `console` 或 `ssh`，`password` 可為
    `None`；輸出在 `stdout`。
  - `clones(deadline)`：context manager，把目前環境存成暫時映像並給出兩個 `Session`，離開時刪除；只有容器層支援。
- pty 的互動（等待提示、輸入密碼與命令、`exit`）集中在 `tools/environments/terminal.py`，各層只提供開終端機的命令列。
  理由：三層的互動相同；密碼只寫入 pty，不進命令列。
- 案例的輸出由 `judge.py` 的包裝指令在目標內以 `umask 077` 寫成 `"$@" >檔案 2>&1`。理由：stdout 與 stderr 保留實際
  順序，「提醒在最後一行」才能驗證；VM 背景執行時也不需另外傳回輸出。
- 帶入值由 `put` 寫成環境檔，包裝指令以 `set -a; . 檔案` 載入；值以 `shlex.quote` 引號。
- 多個案例失敗時，紀錄的 `reason` 取第一個失敗案例的原因。理由：紀錄每個環境與系統版本只有一筆、欄位不變。

### 目標端腳本

- 檔頭、嚴格模式、`lib/common.sh` 與驗證腳本依 001 的 `contracts/script-contract.md`；名稱、宣告的環境與
  `image-build` 依 `contracts/scripts.md`「腳本與宣告」。載入 `lib/` 的兩行寫法依 research.md R2。
- `linux/lib/system.sh`（T012）提供下列函式。理由：各腳本的 task 可同時實作。
  - `provision_environment [根目錄前綴]`：印出 `none`、`system-container`、`vm` 或 `physical`。前綴只供單元測試。
  - `provision_no_args "$@"`：有參數就停止，訊息不含參數。
  - `provision_value <變數名>`：印出生效的值；不合規則時停止。
  - `provision_install <套件>...`：只裝缺少的；沒有服務管理程式時清除這次多出的 SSH 主機金鑰。
  - `provision_write_file <路徑> <權限>`：內容取自標準輸入，有變才寫入；以 `PROVISION_CHANGED` 回報 `1` 或 `0`。
  - `provision_service <名稱>`：設為開機啟動並啟動；`none` 環境印「略過」。
  - `provision_refuse_in_cloud_init`：在 cloud-init 服務內執行時停止並說明改用 `systemd-run`。
- 沒有宣告的環境被串接時，印「略過：原因」並以 0 結束；每個略過的步驟各印一行。
- 回報成功前讀回實際狀態；重跑結果相同。

### 案例與實測

- 每支腳本的案例在 `cases/linux/<發行版>/<名稱>.json`，需要前置時另有 `<名稱>.setup.sh`。宣告的每個環境在每個支援的
  系統版本至少一個案例，內容至少涵蓋 `quickstart.md` 第 3 節該腳本的列。前置腳本自己建立狀態，只有 `quickstart.md`
  指定的情況才依賴其他腳本。
- 腳本的 task 完成前，以 `uv run python -m tools test <環境> --script <路徑>` 實測它宣告的每個環境（系統容器需要時用
  `sg incus-admin -c '<指令>'`）。每個 VM 用 2 GB，同時執行的 task 依可用記憶體分批。
- 實作期間寫出的 `records/` 不 commit，最後由 T037 產生全部紀錄。理由：之後修改函式檔會讓先前的紀錄失效。
- 每個 task 只 commit 自己列出的檔案；`linux/*/index.tsv` 與 `docs/scripts.md` 只在各階段結尾的 task 重新產生，
  `research.md` 也只在那些 task 修改。理由：同時執行的 task 不改同一個檔案。

---

## Phase 1: Setup

沿用 001 的結構與工具，沒有初始化工作。

---

## Phase 2: Foundational

**Purpose**: 實測工具的擴充與 `lib/system.sh`。plan「實作順序的依據」要求先有工具才寫腳本。完成前不開始 User Story。

- [X] T001 [P] 在 `tools/records.py` 增加 `data-model.md` 實測紀錄.reason 的六個固定原因常數（`實測紀錄.schema` 維持 1、欄位不變）；測試寫在 `tests/test_records.py`，含舊紀錄仍可讀取
- [X] T002 [P] 在 `tools/scripts.py` 解析函式檔的載入關係（`data-model.md` 腳本：載入的函式檔.載入的函式檔），並依 `data-model.md`「內容指紋」把函式檔與該腳本的兩個案例檔納入指紋；測試寫在 `tests/test_scripts.py`，含其他腳本新增案例時指紋不變（US5-4）、修改案例後指紋改變（US5-3），以及 repo 內 `records/` 的 24 筆紀錄仍是有效的通過紀錄
- [X] T003 [P] 依 `contracts/test-cases.md`「欄位」在新檔 `tools/cases.py` 實作讀取與檢查（含每個宣告環境與系統版本至少一個案例、`env` 名稱與隨機值、`reboot` 與 `compare_image` 的環境限制、`password` 只用於 `console`、不認得的欄位）；測試寫在新檔 `tests/test_cases.py`
- [X] T004 [P] 在 `tools/environments/__init__.py` 增加「共同約定」的 `Session` 方法與 `RebootFailed`，在新檔 `tools/environments/terminal.py` 實作 pty 互動（無密碼的 console 用 `login -f`；無密碼的 SSH 由工具放入一次性金鑰），在 `tools/environments/local.py` 支援 `put`（`reboot` 在本機為不做事，`login` 與 `clones` 不支援）；測試寫在新檔 `tests/test_env_terminal.py`
- [X] T005 [P] 在 `tools/environments/container.py` 實作 `put`、`login` 與 `clones`（暫時映像與兩個容器，失敗時也刪除；research.md R19）；以指令替身測試，寫在 `tests/test_env_container.py`
- [X] T006 [P] 在 `tools/environments/system_container.py` 實作 `put`、`login` 與 `reboot`（`incus restart` 後等網路就緒；research.md R19）；以指令替身測試，寫在 `tests/test_env_system_container.py`
- [X] T007 [P] 在 `tools/environments/vm.py` 實作 `put`、背景執行的 `run_script`（連線中斷不算失敗）、以開機識別碼改變確認的 `reboot`、`login`（Ubuntu 以 `script` 包住 `login`），以及 guest agent 的 virtio-serial 通道（research.md R9、R19）；以指令替身測試，寫在 `tests/test_env_vm.py`
- [X] T008 [P] 在 `tools/judge.py` 依 `contracts/test-cases.md`「流程」「提供給前置與驗證腳本的變數」「比較映像」實作案例判定：每個案例全新環境與自己的時限、`platforms` 過濾、隨機值、全部案例都執行、每案一行結果與總結；沒有案例時流程與 001 相同。更新 `tools/__main__.py` 的 `--timeout` 說明；測試寫在 `tests/test_judge.py`（US5-1、US5-2）
- [X] T009 [P] 在 `tools/check.py` 增加 `library` 與 `cases` 規則，並讓 `syntax`、`lint`、`format` 檢查 `cases/` 的前置腳本（`contracts/scripts.md`「共用函式檔」）；測試寫在 `tests/test_check.py`
- [X] T010 執行單元測試、`check`、`selftest`，修正 `tools/` 與 `tests/` 的整合問題；沒有案例時的行為 MUST 與 001 相同
- [X] T011 在 repo 之外的暫時複本為 `demo-base.sh` 加上含帶入值、重開機、console 與 SSH 登入、比較映像的暫時案例，在三個實測層實際執行，修正 `tools/environments/`、`tools/judge.py` 與對應的 `tests/test_env_*.py`；暫時案例與紀錄不進 repo
- [X] T012 在新檔 `linux/lib/system.sh` 實作「共同約定」列出的函式：環境判斷依 `data-model.md`「執行環境」與 research.md R1，值的規則依 `data-model.md` 帶入的值.PROVISION_TIMEZONE、帶入的值.PROVISION_NTP_SERVER、帶入的值.PROVISION_APT_MIRROR、帶入的值.PROVISION_DNS、帶入的值.PROVISION_WAIT_TIMEOUT，套件安裝依 R5；測試寫在新檔 `tests/test_system_lib.py`（含四種環境的判斷）

**Checkpoint**: 單元測試、`check`、`selftest` 通過；001 的紀錄仍有效。

---

## Phase 3: User Story 2 - 建立可管理主機的使用者 (Priority: P1) 🎯 MVP

**Goal**: 建立固定的 `bigred`，可帶入密碼；使用公開預設值時持續提醒。

**Independent Test**: 帶入密碼、不帶密碼、改過密碼後重跑三種情況，核對能否登入與是否提醒。

- [X] T013 [US2] 依 `data-model.md`「`bigred` 帳號」與 research.md R4、R7 建立 `linux/lib/account.sh`、`linux/alpine/bigred.sh`、`linux/alpine/bigred.verify.sh`、`linux/ubuntu/bigred.sh`、`linux/ubuntu/bigred.verify.sh`、`cases/linux/alpine/bigred.json`、`cases/linux/alpine/bigred.setup.sh`、`cases/linux/ubuntu/bigred.json`、`cases/linux/ubuntu/bigred.setup.sh`；密碼依 `data-model.md` 帶入的值.PROVISION_BIGRED_PASSWORD，`PROVISION_PASSWORD_REMINDER=defer` 時不印提醒；函式為 `provision_password_is_default`、`provision_password_reminder` 與安裝登入提醒（US2-1 到 US2-5、SC-003、SC-004、兩個 UID 的 Edge）；確認 26.04 的 sudo-rs 在登入時能執行密碼判斷
- [X] T014 [US2] 執行 `uv run python -m tools index` 更新 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`，並在 `specs/002-linux-system-settings/research.md` 的 R7 與「仍待確認的項目」記下 sudo-rs 的實測結果

**Checkpoint**: `bigred.sh` 在三層案例全部通過。

---

## Phase 4: User Story 3 - 設定 SSH (Priority: P2)

**Goal**: 主機之間能免密碼互連，映像不含任何私鑰。

**Independent Test**: VM 上以產生的金鑰登入自己；容器內確認沒有私鑰，再比較同一映像兩個容器的金鑰。

- [X] T015 [US3] 依 research.md R15 與 `contracts/scripts.md`「映像建置」建立 `linux/lib/ssh.sh`、`linux/alpine/ssh.sh`、`linux/alpine/ssh.verify.sh`、`linux/ubuntu/ssh.sh`、`linux/ubuntu/ssh.verify.sh`、`cases/linux/alpine/ssh.json`、`cases/linux/alpine/ssh.setup.sh`、`cases/linux/ubuntu/ssh.json`、`cases/linux/ubuntu/ssh.setup.sh`，含 `/usr/local/sbin/provision-ssh-keys` 與 `compare_image` 案例（US3-1 到 US3-5、SC-005）；確認 Alpine 密碼欄由 `!` 改為 `*` 後可用金鑰登入
- [X] T016 [US3] 執行 `uv run python -m tools index` 更新 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`，並在 `specs/002-linux-system-settings/research.md` 的 R15 與「仍待確認的項目」記下 Alpine 金鑰登入的實測結果

**Checkpoint**: `ssh.sh` 在三層案例全部通過。

---

## Phase 5: User Story 4 - 單獨執行某一項設定 (Priority: P2)

**Goal**: 每一項設定可單獨執行，台灣預設值可覆寫。

**Independent Test**: 全新 VM 上逐支執行並讀回；再以覆寫值執行一次。

每個 task 建立腳本、成對的驗證腳本與案例定義，需要前置時另建同名的 `.setup.sh`。

- [X] T017 [P] [US4] 啟用 swap（research.md R10；US4-1 與已有 swap、空間不足的 Edge）：`linux/alpine/swap-on.sh`、`linux/alpine/swap-on.verify.sh`、`linux/ubuntu/swap-on.sh`、`linux/ubuntu/swap-on.verify.sh`、`cases/linux/alpine/swap-on.json`、`cases/linux/alpine/swap-on.setup.sh`、`cases/linux/ubuntu/swap-on.json`、`cases/linux/ubuntu/swap-on.setup.sh`；確認重開機後啟用（含 Alpine 由 fstab 啟用）
- [X] T018 [P] [US4] 停用 swap（research.md R10；US4-2 與名稱像 swap 的 Edge）：`linux/alpine/swap-off.sh`、`linux/alpine/swap-off.verify.sh`、`linux/ubuntu/swap-off.sh`、`linux/ubuntu/swap-off.verify.sh`、`cases/linux/alpine/swap-off.json`、`cases/linux/alpine/swap-off.setup.sh`、`cases/linux/ubuntu/swap-off.json`、`cases/linux/ubuntu/swap-off.setup.sh`；確認遮罩 `swap.target` 重開機後有效
- [X] T019 [P] [US4] 網路參數（research.md R11；US4-6）：`linux/alpine/network.sh`、`linux/alpine/network.verify.sh`、`linux/ubuntu/network.sh`、`linux/ubuntu/network.verify.sh`、`cases/linux/alpine/network.json`、`cases/linux/ubuntu/network.json`
- [X] T020 [P] [US4] 時區與校時（research.md R12；US4-3、US4-4、US5-1）：`linux/alpine/time.sh`、`linux/alpine/time.verify.sh`、`linux/ubuntu/time.sh`、`linux/ubuntu/time.verify.sh`、`cases/linux/alpine/time.json`、`cases/linux/ubuntu/time.json`；值依 `data-model.md` 帶入的值.PROVISION_TIMEZONE、帶入的值.PROVISION_NTP_SERVER
- [X] T021 [P] [US4] 開機腳本服務（research.md R13；US4-7；兩個發行版宣告的環境不同）：`linux/alpine/boot-scripts.sh`、`linux/alpine/boot-scripts.verify.sh`、`linux/ubuntu/boot-scripts.sh`、`linux/ubuntu/boot-scripts.verify.sh`、`cases/linux/alpine/boot-scripts.json`、`cases/linux/ubuntu/boot-scripts.json`
- [X] T022 [P] [US4] 鎖定 root 與免密碼 sudo（research.md R16；FR-017 與沒有其他 sudo 帳號的 Edge）：`linux/alpine/sudo.sh`、`linux/alpine/sudo.verify.sh`、`linux/ubuntu/sudo.sh`、`linux/ubuntu/sudo.verify.sh`、`cases/linux/alpine/sudo.json`、`cases/linux/alpine/sudo.setup.sh`、`cases/linux/ubuntu/sudo.json`、`cases/linux/ubuntu/sudo.setup.sh`
- [X] T023 [P] [US4] Alpine 套件來源（FR-022；US4-8）：`linux/alpine/apk.sh`、`linux/alpine/apk.verify.sh`、`cases/linux/alpine/apk.json`
- [X] T024 [P] [US4] apt 來源與停用自動更新（research.md R17；US4-3、US4-4、US4-8、US4-10）：`linux/ubuntu/apt.sh`、`linux/ubuntu/apt.verify.sh`、`cases/linux/ubuntu/apt.json`；鏡射站依 `data-model.md` 帶入的值.PROVISION_APT_MIRROR
- [X] T025 [P] [US4] 移除 cloud-init（research.md R14；US4-11 與逾時的 Edge）：`linux/ubuntu/cloud-init-remove.sh`、`linux/ubuntu/cloud-init-remove.verify.sh`、`cases/linux/ubuntu/cloud-init-remove.json`、`cases/linux/ubuntu/cloud-init-remove.setup.sh`；時限依 `data-model.md` 帶入的值.PROVISION_WAIT_TIMEOUT；量測實測中的等待時間
- [X] T026 [P] [US4] 語系與鍵盤（research.md R17；US4-12）：`linux/ubuntu/locale.sh`、`linux/ubuntu/locale.verify.sh`、`cases/linux/ubuntu/locale.json`
- [X] T027 [P] [US4] netplan（research.md R17；US4-13、US4-14）：`linux/ubuntu/netplan.sh`、`linux/ubuntu/netplan.verify.sh`、`cases/linux/ubuntu/netplan.json`、`cases/linux/ubuntu/netplan.setup.sh`
- [X] T028 [US4] 執行 `uv run python -m tools index` 更新 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`，並在 `specs/002-linux-system-settings/research.md` 的 R10、R14 與「仍待確認的項目」記下 swap 重開機與等待時限的實測結果

**Checkpoint**: 上列腳本各自通過它宣告的環境的案例。

---

## Phase 6: User Story 1 - 一次把主機設定到可用基準 (Priority: P1)

**Goal**: 基礎系統初始化與一鍵基準設定。排在其他腳本之後，因為它串接全部腳本（plan「實作順序的依據」）。

**Independent Test**: 每個支援版本的全新 VM 執行一鍵基準兩次並重開機，逐項讀回。

- [X] T029 [US1] 依 research.md R6、R8、R9 與 `data-model.md`「常用工具」「MKS 儀表板」建立 `linux/lib/base.sh`、`linux/alpine/base.sh`、`linux/alpine/base.verify.sh`、`linux/ubuntu/base.sh`、`linux/ubuntu/base.verify.sh`、`cases/linux/alpine/base.json`、`cases/linux/alpine/base.setup.sh`、`cases/linux/ubuntu/base.json`、`cases/linux/ubuntu/base.setup.sh`；Alpine 串接 `apk.sh` 並設定 DNS（`data-model.md` 帶入的值.PROVISION_DNS；US4-3、US4-4、US4-9）；案例涵蓋 US1-5、US3-3、US5-5；確認 22.04 的 `7zip` 是否有 `7z` 命令，以及 Alpine 的 guest agent 重開機後執行中
- [X] T030 [US1] 依 `contracts/scripts.md`「一鍵基準的順序」建立 `linux/alpine/baseline.sh`、`linux/alpine/baseline.verify.sh`、`linux/ubuntu/baseline.sh`、`linux/ubuntu/baseline.verify.sh`、`cases/linux/alpine/baseline.json`、`cases/linux/ubuntu/baseline.json`：改動系統前檢查全部帶入值（含空字串密碼）與 `provision_refuse_in_cloud_init`；密碼從環境移除後只傳給 `bigred.sh`，理由是其他腳本不需要它（`data-model.md` 帶入的值.PROVISION_BIGRED_PASSWORD）；提醒在最後一行只印一次，失敗時也印（US1-1 到 US1-4、FR-003、FR-007、SC-001、SC-002）
- [X] T031 [US1] 執行 `uv run python -m tools index` 更新 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`，並在 `specs/002-linux-system-settings/research.md` 的 R6、R9 與「仍待確認的項目」記下 `7z` 與 guest agent 的實測結果

**Checkpoint**: `baseline.sh` 在三層案例全部通過。

---

## Phase 7: User Story 5 - 驗證系統設定 (Priority: P2)

**Goal**: 多案例實測由發佈步驟核對。工具本體已在 Phase 2 完成，這裡補上發佈核對與自我檢查。

**Independent Test**: 示範腳本定義會通過與會失敗的案例，執行實測與發佈核對；修改案例定義後重新核對。

- [X] T032 [P] [US5] 在 `tools/release.py` 讓上一版的取出包含 `cases/`（上一版沒有該目錄時視為沒有案例；research.md R18）；在 `tests/test_release.py` 以暫時的 git repo 驗證修改案例定義後該腳本為「內容已改變」、其他腳本的紀錄仍有效（US5-3、US5-4）
- [X] T033 [P] [US5] 在 `tools/selftest.py`、`tests/fixtures/selftest/cases.json` 與 `tests/fixtures/selftest/` 的新示範腳本、驗證腳本與案例檔加入一個會通過、一個會失敗的多案例示範，以及 `cases`、`library` 規則各一例；測試寫在 `tests/test_selftest.py`（US5-2）

**Checkpoint**: `selftest` 與單元測試通過。

---

## Phase 8: Polish

- [X] T034 [P] 在 `README.md` 加上系統設定的用法、帶入值、密碼的安全帶入方式（research.md R4）、映像的金鑰產生步驟與 `infra` 首次開機寫法（`contracts/scripts.md`）
- [X] T035 依 `quickstart.md` 第 4 節在 Ubuntu 與 Alpine 容器依序執行供映像建置的腳本並確認沒有私鑰（US4-15、SC-005），修正 `linux/` 內未通過的腳本
- [X] T036 依 `quickstart.md` 第 1 節執行 `doctor`、單元測試、`check`、`selftest`，修正 `linux/`、`cases/`、`tools/`、`tests/` 未通過的項目；索引過期時重新產生 `linux/alpine/index.tsv`、`linux/ubuntu/index.tsv`、`docs/scripts.md`
- [X] T037 依 `quickstart.md` 第 5 節執行 `uv run python -m tools verify`（可用 `test --script` 分批）與 `affected`，修正失敗的項目後重測，commit `records/linux/` 中由工具產生的紀錄（MUST NOT 手動修改）

---

## Dependencies & Execution Order

- Phase 2 → 各 User Story → Polish。
- Foundational：T001 到 T004 可同時做；T005 到 T009 在它們之後可同時做；之後 T010 → T011 → T012。
- US2（T013、T014）與 US3（T015、T016）：只依賴 Foundational。`ssh.sh` 的案例以前置自建使用者，不依賴 `bigred.sh`。
- US4（T017 到 T028）：只依賴 Foundational。
- US1：`base.sh` 依賴 `apk.sh`（T023）；`baseline.sh` 依賴 T013、T015、US4 全部與 T029。
- US5（T032、T033）：只依賴 Foundational，可在任何 User Story 同時做。
- Polish：T034 可先寫；T035 到 T037 依序做，且依賴全部 User Story。
- Phase 的順序依相依關係排列，不完全依優先序：US1 是 P1，但要串接其他故事的腳本。

## Parallel Examples

```text
Foundational：T001 + T002 + T003 + T004 → T005 + T006 + T007 + T008 + T009 → T010 → T011 → T012
US2、US3：T013 → T014；T015 → T016（兩個故事的結尾 task 改同一批檔案，依序做）
US4：T017 + T018 + T019 + T020 + T021 + T022 + T023 + T024 + T025 + T026 + T027 → T028
US1：T029 → T030 → T031（沒有可平行的工作）
US5：T032 + T033
```

## Implementation Strategy

1. **MVP**：Foundational 與 US2，可單獨建立使用者並驗證密碼與提醒。
2. 加入 US3、US4，每支腳本各自通過案例即可使用。
3. 加入 US1 的一鍵基準，再做 US5 的發佈核對。
4. 最後做 Polish，產生全部紀錄。

## Notes

下列事項需要維護者或 push 才能完成，不列為 task：

- 在實體機確認一鍵基準（沒有實測環境；plan「風險與實作時要確認的事」）。
- push 後在 GitHub Actions 確認離線檢查、自我檢查與單元測試通過。
- 合併到 `main` 後執行 `release <版本> --dry-run` 核對，再決定是否發佈。
- 下游 `images`、`infra` 改用新的腳本名稱與 `infra` 的首次開機寫法（research.md R3、R14）。

## Phase 9: Convergence

- [X] T038 CRITICAL：沒有做事時改為回報「略過」，不回報「成功」：`linux/alpine/ssh.sh`、`linux/ubuntu/ssh.sh`（需要時含 `linux/lib/ssh.sh`）、`linux/ubuntu/boot-scripts.sh`，以及 `linux/alpine/network.sh`、`linux/ubuntu/network.sh` 沒有服務管理程式時的路徑，目前重跑且沒有任何改動仍固定印出「成功：」；依設定檔、金鑰、帳號與服務是否有改動決定結果，並在對應的 `.verify.sh` 確認第二次執行標明「略過」且沒有「成功：」 per Constitution VIII (contradicts)
- [X] T039 在 `linux/alpine/base.sh`、`linux/ubuntu/base.sh` 沒有服務管理程式時標明「略過」產生 SSH 金鑰，並在 `linux/alpine/base.verify.sh`、`linux/ubuntu/base.verify.sh` 的容器環境確認這一行，且沒有主機金鑰與使用者金鑰（T029 列出的 US3-3 目前沒有被 `base` 的案例驗證）；完成 T038 與本項後，重測內容指紋改變的腳本（含串接它們的 `baseline.sh`）並 commit 工具產生的 `records/linux/` per US3/AC3 (partial)
