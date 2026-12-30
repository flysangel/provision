# Implementation Plan: Ubuntu 桌面環境與桌面軟體

**Branch**: `005-ubuntu-desktop` | **Date**: 2026-12-30 | **Spec**: [spec.md](./spec.md)

**Note**: This template is filled in by the `/speckit-plan` command; its definition describes the execution workflow.

## Summary

在 Ubuntu 上安裝可遠端登入的 LXQt 或 XFCE、桌面勾選安裝器與桌面軟體，共 11 支腳本。

- **桌面**：先執行一鍵基準，再安裝 xrdp、fcitx5 注音與中文字型。沿用套件自己的登入流程，不改寫套件的設定檔。
- **勾選安裝器**：內嵌的 Bash 程式，以 001 的入口下載整組，再逐項執行。
- **桌面軟體**：第三方套件庫比對金鑰指紋；IntelliJ IDEA 與字型固定版本並比對校驗碼；只提供最新版的列入例外清單。
- **實測**：002 的案例增加遠端桌面登入，並實際輸入注音。

不修改 `linux/run.sh` 與既有的 `linux/lib/`，所以 001 到 004 的紀錄維持有效。
技術決定、實測結果與 `plan-input.md` 的逐項對照見 [research.md](./research.md)。

## Technical Context

**Language/Version**: 目標機器：Bash 5；維護工具：Python 3.12 以上，以 uv 執行

**Primary Dependencies**: Python 只用標準函式庫。目標機器使用 Ubuntu 套件庫、四個第三方套件庫（Mozilla、Google、Microsoft、Lens），以及四個直接下載。
維護者的機器新增外部命令 `xfreerdp3`、`Xvfb` 與 `xdotool`，只用於遠端桌面的實測

**Storage**: 檔案。目標機器上的檔案見 [data-model.md](./data-model.md#目標機器上的檔案)；案例與紀錄沿用 `cases/`、`records/`

**Testing**: `uv run python -m unittest discover -s tests -t .`（單元與本機整合測試；三層實測另以 `tools test` 執行）

**Target Platform**: x86-64 的 Ubuntu 22.04、24.04、26.04；維護工具：Linux，單元測試也可在 Windows 執行

**Project Type**: 腳本庫加上維護用的命令列工具

**Performance Goals**: spec 沒有效能要求。等待網路恢復的時限沿用 `PROVISION_WAIT_TIMEOUT`，預設 600 秒

**Constraints**: 密碼只由環境變數帶入；附帶內容內嵌在 `.sh`；三份確定的清單與 spec 完全相同；第三方金鑰固定指紋；
不更動已有的個人設定；映像不留私鑰；001 的發佈範圍與既有紀錄不變；維護工具沒有第三方依賴

**Scale/Scope**: 11 支腳本與成對的驗證腳本、5 個新的共用函式檔、每支腳本的案例定義，以及 `tools/` 的遠端桌面登入

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| 原則 | Phase 0 前 | Phase 1 後 | 依據 |
|---|---|---|---|
| I. 文件語言 | 通過 | 通過 | 文件使用繁體中文，規範詞保留英文 |
| II. 內容有依據 | 通過 | 通過 | research 區分實測、查證與舊腳本，並列出待確認的項目 |
| III. 機密值與預設密碼 | 通過 | 通過 | 只有公開預設值；可覆寫；結尾、console、SSH 與圖形登入都提醒（R5） |
| IV. 公開 repo | 通過 | 通過 | 執行檔都在執行當下從上游下載 |
| V. 以已發佈的版本取用 | 通過 | 通過 | 安裝器用 001 的入口決定一次版本，並顯示版本與來源（R6） |
| VI. 驗證過才發佈 | 通過 | 通過 | 新的函式檔與案例依 002 的規則納入指紋 |
| VII. 明確的支援平台 | 通過 | 通過 | 三個 Ubuntu 版本都實測；其他系統由入口拒絕 |
| VIII. 腳本的共同規矩 | 通過 | 通過 | 桌面自己串接一鍵基準；先檢查再改動、讀回狀態；沒做事時寫「略過」 |
| IX. 外部下載固定版本並驗證 | 通過 | 通過 | 兩個固定版本並比對；GitKraken、Postman、Lens、Chrome 與兩種擴充功能只提供最新版，列入例外清單（R7、R9） |
| X. 實作語言 | 通過 | 通過 | 目標端是 Bash；`Xsession.d` 與 `profile.d` 是系統規定的 sh 寫法，內嵌在 `.sh`。維護工具是 Python |

沒有需要說明理由的違反項目。

## Project Structure

### Documentation (this feature)

```text
specs/005-ubuntu-desktop/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── scripts.md           # 腳本、帶入值、輸出、映像與安裝器
│   └── test-cases.md        # 案例的遠端桌面登入
└── tasks.md                 # 由 /speckit-tasks 產生
```

### Source Code (repository root)

```text
linux/
├── run.sh                   # 不修改
├── lib/                     # 既有檔案不修改
│   ├── desktop.sh           # 新增：桌面共同的套件、設定、使用者、提醒、金鑰
│   ├── desktop-installer.sh # 新增：勾選安裝器與隱藏的捷徑
│   ├── apt-source.sh        # 新增：第三方套件庫與指紋
│   ├── user-settings.sh     # 新增：放入或重設使用者的預設設定
│   └── desktop-apps.sh      # 新增：固定版本的表、下載比對與取代、選單項目
└── ubuntu/                  # 每支都有成對的 .verify.sh
    ├── lxqt.sh、xfce.sh
    ├── chrome.sh、vscode.sh、libreoffice.sh
    └── intellij-idea.sh、gitkraken.sh、lens.sh、postman.sh、gpicview.sh、vlc.sh

cases/linux/ubuntu/          # 每支腳本的案例與前置腳本

tools/
├── cases.py                 # via: rdp 與 input 的規則
├── judge.py                 # 傳遞 input；只在需要時檢查用戶端
├── doctor.py                # 提示缺少的用戶端
└── environments/
    ├── rdp.py               # 新增：虛擬畫面、轉送、登入與按鍵
    ├── system_container.py  # 提供連到 3389 的命令
    └── vm.py                # 同上

tests/
├── test_desktop_lib.py、test_desktop_installer.py、test_apt_source_lib.py   # 新增
├── test_user_settings_lib.py、test_desktop_apps_lib.py、test_env_rdp.py     # 新增
└── test_cases.py、test_doctor.py、test_judge.py                             # 增加案例

docs/download-exceptions.md  # 增加六個例外
docs/scripts.md、linux/ubuntu/index.tsv   # 由 tools index 重新產生
README.md                    # 桌面腳本的用法與帶入密碼的方式
```

**Structure Decision**: 沿用 001 到 004 的結構，只增加既有種類的檔案，所以發佈範圍不變。

## 實作順序的依據

1. 先擴充實測工具的遠端桌面登入：沒有它就無法驗證桌面。沒有使用 `rdp` 的案例 MUST 先確認行為不變。
2. `lib/apt-source.sh`、`lib/user-settings.sh` 與 `lib/desktop-apps.sh` 互不相依，可同時進行，各自先完成單元測試。
3. `lib/desktop.sh` 完成後寫 `xfce` 與 `lxqt`；勾選安裝器在 `lxqt` 之前完成單元測試。
4. 桌面軟體各自獨立，但「由選單開啟」的案例要用桌面腳本當前置，所以在桌面之後。

## 風險與實作時要確認的事

| 項目 | 處理 |
|---|---|
| research 列出的四項待確認 | 在寫對應的項目時先以實測確認 |
| FreeRDP 還沒有安裝在維護者的機器 | 管理者已同意；需要 sudo，沒有它時桌面的兩層實測會是「缺少實測工具」，不能發佈 |
| Chromium 類的軟體在系統容器無法開啟 | 開啟的檢查只在 VM；系統容器只驗證安裝與設定 |
| 桌面案例的安裝時間長、VM 記憶體只有 2 GB | 以 `--timeout` 調高時限；記憶體不足時修改 `tools/environments/vm.py`，不影響指紋 |
| 本機磁碟空間：每個桌面 VM 需要數 GB | 分批執行；用完即清除 |
| 上游更換簽章金鑰 | 腳本會停止，由維護者確認後更新指紋 |
| Chrome 或 VS Code 改變自行加入來源的方式 | 驗證腳本確認 `sources.list.d` 沒有其他檔案指向同一個上游 |
| GitKraken 或 Postman 改變查詢版本的網址 | 腳本會停止並說明，不安裝無法確認版本的檔案 |
| 擴充功能下架或商店無法連線 | 視為失敗；重跑會由未完成的標記繼續 |

## Complexity Tracking

沒有違反 constitution 的項目，不需填寫。
