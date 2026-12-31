# Implementation Plan: Windows 帳號、遠端桌面與登入設定

**Branch**: `007-windows-accounts-rdp` | **Date**: 2026-12-31 | **Spec**: [spec.md](./spec.md)

**Note**: This template is filled in by the `/speckit-plan` command; its definition describes the execution workflow.

## Summary

在 006 的整批執行、選單、還原與實機驗證上，增加五個設定項目與一個狀態檢查。

- **帳號**：依清單建立並可遠端桌面登入；以密碼的變更時間判斷是否仍是公開預設值，不靠反覆登入，每次登入時提醒。
- **登入設定**：使用內建的 Active Setup，每個使用者只套用一次。
- **多人遠端桌面**：用戶端由自己的腳本安裝 TermWrap v0.7，確認真的生效，否則設回；Server 安裝內建的工作階段主機角色。兩者預設關閉。
- **關機選項**：機器層級的政策值。
- **驗證**：擴充案例流程，以 FreeRDP 實際連線，結果仍經序列埠讀回。

不修改 `windows/lib/common.ps1` 與 `linux/`，所以 006 七個項目與 001 到 005 的紀錄維持有效。
技術決定、待實測的事與 `plan-input.md` 的逐項對照見 [research.md](./research.md)。

## Technical Context

**Language/Version**: 目標機器：Windows PowerShell 5.1；維護工具：Python 3.12 以上，以 uv 執行

**Primary Dependencies**: Python 只用標準函式庫。目標機器執行時下載 TermWrap v0.7，固定校驗碼；其他都是 Windows 內建的功能。
維護者的機器沿用 006 的 QEMU 工具，以及 005 已使用的 `xfreerdp3` 與 `Xvfb`

**Storage**: 檔案與登錄，位置沿用 006；另有 `%ProgramFiles%\provision\` 的小程式、`HKLM\SOFTWARE\provision-password` 的密碼狀態（不含密碼）

**Testing**: `uv run python -m unittest discover -s tests -t .`（單元測試；PowerShell 5.1 的測試在 Windows 執行，實機驗證另以 `tools test windows-vm` 執行）

**Target Platform**: 與 006 相同的四個 x64 Windows 版本；TermWrap 只用於 Windows 10 22H2 與 11 24H2，工作階段主機只用於 Server 2022 與 2025

**Project Type**: 腳本庫加上維護用的命令列工具

**Performance Goals**: spec 沒有效能要求。實機驗證每個案例的時限沿用 7200 秒

**Constraints**: 全程不需人操作、不等待視窗、不自行重開機；密碼只由環境變數帶入；不改寫 `termsrv.dll`、不更動防毒設定、不重設 RDS 寬限期；
能以 SYSTEM 執行；TermWrap 切換服務時，前景連線中斷仍要完成

**Scale/Scope**: 五個新項目、一個狀態檢查，並修改整批入口與選單；四個系統，新增或重測 32 份紀錄，合計 60 份

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| 原則 | Phase 0 前 | Phase 1 後 | 依據 |
|---|---|---|---|
| I. 文件語言 | 通過 | 通過 | 文件與輸出使用繁體中文；登入提醒另附英文 |
| II. 內容有依據 | 通過 | 通過 | 查證與待實測分開標示；上游寫需要 Visual C++ 與檔案不符，已更正（R8） |
| III. 機密值與預設密碼 | 通過 | 通過 | 密碼不進檔案、記錄與輸出；公開預設值可覆寫，結尾與每次登入都提醒（R3、R4） |
| IV. 公開 repo | 通過 | 通過 | TermWrap 在執行當下從上游下載，repo 不放執行檔 |
| V. 以已發佈的版本取用 | 通過 | 通過 | 沿用 006 的版本決定；選單的指令固定同一版本 |
| VI. 驗證過才發佈 | 通過 | 通過 | 新項目與受影響的 `provision`、`menu` 都要有四個系統的紀錄 |
| VII. 明確的支援平台 | 通過 | 通過 | 不適用的系統在改動前拒絕，並以此作為該系統的驗證結果（FR-017） |
| VIII. 腳本的共同規矩 | 通過 | 通過 | 每項自行開啟遠端桌面；可重複執行；讀回後才回報；沒有做事時寫「略過」（R5） |
| IX. 外部下載固定版本並驗證 | 通過 | 通過 | zip 與取出的 DLL 都固定 SHA-256，已自行下載量測 |
| X. 實作語言 | 通過 | 通過 | 目標端是 PowerShell 5.1；維護工具是 Python。提醒用的 `.cmd` 只負責從 SSH 的 `cmd.exe` 啟動 PowerShell，沒有判斷邏輯 |

沒有需要說明理由的違反項目。TermWrap 的授權風險是 spec 已記載、由維護者承擔的決定。

## Project Structure

### Documentation (this feature)

```text
specs/007-windows-accounts-rdp/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── scripts.md           # 用法、環境變數、提醒、選單與狀態檢查
│   ├── tools-cli.md         # 維護工具的擴充
│   └── test-cases.md        # steps 流程與必要的案例
└── tasks.md                 # 由 /speckit-tasks 產生
```

### Source Code (repository root)

```text
windows/
├── lib/remote-desktop.ps1        # 新增：第二個內嵌區段的原稿；不發佈
├── logon-settings.ps1            # 新增
├── accounts.ps1                  # 新增
├── hide-shutdown.ps1             # 新增
├── termwrap.ps1                  # 新增
├── rds-host.ps1                  # 新增
├── remote-desktop-status.ps1     # 新增：狀態檢查的入口
├── *.verify.ps1                  # 上列每支都新增一支
├── provision.ps1、menu.ps1       # 修改：結尾的提醒、風險確認
└── flags.json、menu.json         # 修改：五個項目

tools/
├── windows_scripts.py            # 修改：項目、入口、第二個區段與指紋
├── windows_check.py              # 修改：預設關閉的旗標、適用系統與禁止的寫法
├── windows_cases.py              # 修改：steps 與 environment
├── windows_judge.py              # 修改：執行 steps
├── records.py、doctor.py         # 修改：新的原因、提示
└── environments/
    ├── rdp.py                    # 修改：開放共用的用戶端啟動部分，005 的行為不變
    ├── windows_vm.py             # 修改：3389 轉送、測試密碼、連線與判定
    └── windows/control.ps1       # 修改：列舉與登出工作階段

cases/windows/                    # 新項目的案例；修改 provision 與 menu 的案例
records/windows/                  # 實測紀錄
tests/test_windows_*.py           # 單元測試
docs/scripts.md、README.md        # 修改：用法、授權風險與限制
```

**Structure Decision**: 沿用 006 的目錄與流程。遠端桌面共用的程式另成一個內嵌區段，避免修改全部腳本共用的區段。

## 實作順序

1. 維護工具：項目與入口、第二個區段、`steps` 與 `environment`、遠端桌面連線，以假的工作階段測試。
2. **先確認會影響設計的事**：以最小的腳本在 VM 確認 TermWrap 能載入且不被攔截、讀得到服務的記憶體、工作階段主機能讓三人連線、
   工作列縮圖與 `NoClose` 有效、重新連線時的提醒方式。結果寫回 research。
3. `remote-desktop.ps1` 與 `accounts`（P1）。
4. `logon-settings`（P2）。
5. `termwrap`、`rds-host`、`remote-desktop-status` 與 `hide-shutdown`（P3）。
6. 整批入口、選單、文件。
7. 完整的實機驗證、由人確認的項目、紀錄。

第 2 步在寫正式腳本之前，避免做完才發現做法不可行。

## 風險與實作時要確認的事

| 項目 | 處理 |
|---|---|
| Defender 在預設環境攔截 TermWrap | US3-2 會做不到。停止並回報維護者；不得加入排除清單（R8） |
| 無法讀取服務的記憶體 | 改為接收 TermWrap 的偵錯訊息；不得只看 DLL 是否載入（R8） |
| 只重新啟動服務不足以生效 | 上游 v0.7 的說明寫要重開機。確定不足時與 FR-009「完成後可同時連線」不符，停止並回報維護者 |
| 縮圖設定在某個系統無效 | 依序試備案；都無效就停止並回報（R6） |
| `NoClose` 在機器層級無效 | 改用 `HidePowerOptions`，並寫明也會影響登入畫面（R7） |
| 沒有網域的 Server 不能讓三人連線 | 停止並回報維護者；不得以其他方式繞過授權（R9） |
| 底層的評估期限 | 用戶端是 90 天；過期要重建，而相同的映像可能已無法取得（006 的 research） |
| 磁碟與記憶體 | 可用 45 GB。原定一次只執行一台 VM，量測後改為最多同時兩台，以 `--platform` 分開執行（research.md R11「資源」） |

## Complexity Tracking

沒有違反 constitution 的項目，不需填寫。
