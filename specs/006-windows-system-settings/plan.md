# Implementation Plan: Windows 系統設定

**Branch**: `006-windows-system-settings` | **Date**: 2026-12-31 | **Spec**: [spec.md](./spec.md)

**Note**: This template is filled in by the `/speckit-plan` command; its definition describes the execution workflow.

## Summary

在四個 Windows 版本上，以單一腳本套用或還原七項系統設定，也能整批執行、從選單勾選，並在實機驗證通過後發佈。

- **腳本**：每項設定一支自足的 PowerShell 5.1 腳本，含套用與還原。共用程式碼內嵌，版本規則與 001 相同。
- **還原**：第一次套用前記錄原值，狀態另存登錄，才能分辨「從未套用」與「記錄遺失」。
- **選單**：產生本機網頁供勾選，組出整批指令；腳本不等待視窗。
- **驗證**：QEMU 的 Windows VM，以虛擬序列埠下令與讀回，不依賴任何被測的設定。
- **發佈**：擴充離線檢查、指紋、紀錄核對與附件；新增 GitHub Windows 工作檢查語法。

不修改 `linux/`，所以 001 到 005 的紀錄維持有效。技術決定、待確認的事與 `plan-input.md` 的逐項對照見 [research.md](./research.md)。

## Technical Context

**Language/Version**: 目標機器：Windows PowerShell 5.1；維護工具：Python 3.12 以上，以 uv 執行

**Primary Dependencies**: Python 只用標準函式庫。目標機器執行時下載 7-Zip 26.07 與 IIS Crypto CLI 4.0，都固定校驗碼。
維護者的機器使用 QEMU、KVM、OVMF、`genisoimage`、`ssh`，以及管理者同意後才安裝的 `swtpm`

**Storage**: 檔案與登錄。目標機器的原值記錄在 `%ProgramData%\provision\state\` 與 `HKLM\SOFTWARE\provision`；案例與紀錄在 `cases/windows/`、`records/windows/`

**Testing**: `uv run python -m unittest discover -s tests -t .`（單元測試；PowerShell 5.1 的測試在 Windows 執行，實機驗證另以 `tools test windows-vm` 執行）

**Target Platform**: x64 的 Windows Server 2022、Windows Server 2025、Windows 10 22H2、Windows 11 24H2，版次見 [data-model.md](./data-model.md#支援的系統)；
維護工具：Linux，語法檢查與單元測試也在 Windows 執行

**Project Type**: 腳本庫加上維護用的命令列工具

**Performance Goals**: spec 沒有效能要求。實機驗證每個案例的時限預設 7200 秒，是沒有量測依據的初始值

**Constraints**: 全程不需人操作、不等待視窗、不自行重開機；`.ps1` 是 UTF-8 with BOM；單支腳本自足；能以 SYSTEM 執行；
Linux 的紀錄與判定不變；管理者同意前不安裝工具、不下載映像

**Scale/Scope**: 七支設定腳本、整批入口、選單，各有驗證腳本與案例；四個系統版本，共 36 份通過紀錄

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| 原則 | Phase 0 前 | Phase 1 後 | 依據 |
|---|---|---|---|
| I. 文件語言 | 通過 | 通過 | 文件與輸出使用繁體中文 |
| II. 內容有依據 | 通過 | 通過 | research 區分查證與待確認；沒有把未實測的 Windows 行為寫成事實 |
| III. 機密值與預設密碼 | 通過 | 通過 | 沒有預設密碼；VM 的密碼隨機產生且不進 repo、紀錄或輸出 |
| IV. 公開 repo | 通過 | 通過 | 第三方程式在執行當下下載；離線檢查拒絕 repo 內的執行檔 |
| V. 以已發佈的版本取用 | 通過 | 通過 | 以 Release 為準，一趟只決定一次，並印出版本與來源（R2、R15） |
| VI. 驗證過才發佈 | 通過 | 通過 | 核對離線檢查、GitHub 的兩個工作與指紋相符的紀錄（R13、R14） |
| VII. 明確的支援平台 | 通過 | 通過 | 四個版本都要有通過紀錄，其他版本與版次在改動前拒絕。各版本以一種版次實測，並寫在 Release 說明（R3） |
| VIII. 腳本的共同規矩 | 通過 | 通過 | 每支可單獨執行、可重複執行、讀回後才回報；沒有做事時寫「略過」 |
| IX. 外部下載固定版本並驗證 | 通過 | 通過 | 7-Zip 與 IIS Crypto 固定校驗碼；ISO 量測後才可使用。OpenSSH 由 Windows Update 提供，由 Windows 驗證簽章，版本跟隨系統（R6、R8、R9） |
| X. 實作語言 | 通過 | 通過 | 目標端是 PowerShell 5.1；選單網頁是腳本產生的內容。維護工具是 Python |

沒有需要說明理由的違反項目。

## Project Structure

### Documentation (this feature)

```text
specs/006-windows-system-settings/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── scripts.md           # 取用、用法、輸出、選單與撰寫約定
│   ├── tools-cli.md         # 維護工具的擴充
│   └── test-cases.md        # 案例格式、流程與必要的案例
└── tasks.md                 # 由 /speckit-tasks 產生
```

### Source Code (repository root)

```text
windows/
├── lib/common.ps1           # 共用區段的原稿；不發佈
├── 7zip.ps1、system-tweaks.ps1、tls.ps1、ipv6.ps1
├── power.ps1、openssh.ps1、windows-update.ps1
├── provision.ps1            # 整批套用、還原與下載整包
├── menu.ps1                 # 勾選選單
├── *.verify.ps1             # 上列每支都有；不發佈
├── flags.json               # 整批執行的旗標
└── menu.json                # 項目、說明、可用的系統與順序

tools/
├── __main__.py              # 修改：新命令
├── check.py                 # 修改：加入 Windows 的規則
├── index.py                 # 修改：docs/scripts.md 的 Windows 一節
├── records.py               # 修改：接受 windows/ 的路徑與新的原因，格式不變
├── release.py               # 修改：Windows 的內容、附件與工作核對
├── doctor.py、selftest.py   # 修改
├── windows_scripts.py       # 新增：掃描、指紋、發佈檔案、embed 與語法檢查
├── windows_check.py         # 新增：離線規則
├── windows_cases.py         # 新增：案例檔
├── windows_judge.py         # 新增：流程與判定
├── windows_image.py         # 新增：量測與建立底層
├── windows-platforms.json   # 新增：映像、校驗碼與期限
└── environments/
    ├── windows_vm.py        # 新增：QEMU、序列埠與重開機
    └── windows/             # 新增：應答檔範本與 VM 內的代理程式

cases/windows/               # 案例與前置腳本
records/windows/             # 實測紀錄
tests/test_windows_*.py      # 單元測試；讀取既有的 tests/cases/
.github/workflows/check.yml  # 修改：新增 windows 工作
.gitattributes               # 修改：*.ps1 固定使用 LF
docs/scripts.md、README.md   # 修改
```

**Structure Decision**: 目標機器的檔案集中在 `windows/`，與 `linux/` 同層。Windows 的維護程式另立模組，只在紀錄、索引、檢查與發佈的入口接上，
避免改變 Linux 的判定。

## 實作順序

1. 工具與共用區段：編碼、檢查、版本規則、整包、GitHub 的 Windows 工作。
2. 七支設定腳本、驗證腳本與案例。
3. 整批入口、選單、紀錄與發佈的擴充、文件。
4. 實機驗證的工具，以假的工作階段測試。
5. **需要管理者先完成的部分**：安裝 `swtpm`、取得與量測 ISO、建立底層、實機驗證、補上預設值與待確認的結果。

第 1 到 4 步不需要 Windows 映像。第 5 步 MUST 等管理者完成磁碟擴充與評估版登記並同意；tasks MUST 把它們標為受阻，不得先執行。

## 風險與實作時要確認的事

| 項目 | 處理 |
|---|---|
| repo 內沒有管理者同意的紀錄 | 第 5 步受阻。沒有實機紀錄時，任何含 `windows/` 的發佈都會被拒絕，包含只改 Linux 的版本；合併到 `main` 前要考慮這一點 |
| 還原使用的預設值還沒有量測 | 取得底層後量測；在此之前「記錄遺失」的案例不能通過，也不能宣稱支援 |
| `NoRecentDocsHistory` 與 OneDrive 的機器層級設定可能無效 | 以互動工作階段確認；無效時把結果寫回 research，並交由維護者決定（R5） |
| 選單需要複製指令 | 依限制設計；要改成直接等待視窗，須由維護者放寬 plan-input（R7） |
| 上游更換 IIS Crypto 的檔案 | 校驗碼不符就停止；需要新的 provision 版本（spec 的 Edge Cases） |
| Windows 11 24H2 Pro 已結束更新 | 依驗證映像支援；換版本時更換映像並重測（R3） |
| 修改共用區段會要求重測 36 份紀錄 | 接受；實測前先完成共用區段 |
| 序列埠、無人安裝與 `swtpm` 都還沒有在這裡執行過 | 先完成 Server 2025 的一支腳本，再擴大範圍 |

## Complexity Tracking

沒有違反 constitution 的項目，不需填寫。
