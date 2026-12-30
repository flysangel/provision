# Implementation Plan: Linux 系統設定

**Branch**: `002-linux-system-settings` | **Date**: 2026-12-30 | **Spec**: [spec.md](./spec.md)

**Note**: This template is filled in by the `/speckit-plan` command; its definition describes the execution workflow.

## Summary

為 Alpine 與 Ubuntu 提供可單獨執行的系統設定腳本，以及把它們依序串起來的一鍵基準設定；同時讓實測能定義多個案例。

- **目標機器**：Alpine 11 支、Ubuntu 14 支 Bash 腳本，共用的判斷與內嵌內容放在 `linux/lib/` 的四個函式檔。
  腳本先判斷執行環境，不適用的步驟標明「略過」。
- **維護者的機器**：擴充 `tools/`，讓案例能指定前置狀態、帶入的值、重開機、登入檢查與比較同一映像的兩個容器。

不修改 `linux/run.sh` 與 `lib/common.sh`，所以 001 的紀錄維持有效。技術決定、實測結果與 `plan-input.md` 的逐項對照見 [research.md](./research.md)。

## Technical Context

**Language/Version**: 目標機器：Bash 5；維護工具：Python 3.12 以上，以 uv 執行

**Primary Dependencies**: Python 只用標準函式庫。目標機器使用套件庫的 chrony、OpenSSH、sudo、qemu-guest-agent 等套件，沒有直接下載的檔案。
維護者的機器使用 001 已列出的外部命令，沒有新增

**Storage**: 檔案。設定檔清單見 [data-model.md](./data-model.md)；案例為 `cases/` 的 JSON 與 Bash；紀錄沿用 `records/`

**Testing**: `uv run python -m unittest discover -s tests -t .`（單元與本機整合測試；三層實測另以 `tools test` 執行）

**Target Platform**: x86-64 的 Alpine 3.25 與 Ubuntu 22.04、24.04、26.04；維護工具：Linux，單元測試也可在 Windows 執行

**Project Type**: 腳本庫加上維護用的命令列工具

**Performance Goals**: spec 沒有效能要求。等待 cloud-init 與套件管理的時限預設 600 秒

**Constraints**: 密碼只由環境變數帶入，不出現在行程清單與輸出；附帶內容內嵌在 `.sh`；001 的發佈範圍、示範腳本的判定與紀錄格式不變；
維護工具沒有第三方依賴；沒有服務管理程式時不留下 SSH 金鑰

**Scale/Scope**: 25 支腳本與成對的驗證腳本、4 個共用函式檔、每支腳本的案例定義，以及 `tools/` 的擴充

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| 原則 | Phase 0 前 | Phase 1 後 | 依據 |
|---|---|---|---|
| I. 文件語言 | 通過 | 通過 | 文件使用繁體中文；本機 console 顯示的內容用英文，因為沒有中文字型，不屬於文件 |
| II. 內容有依據 | 通過 | 通過 | research 區分實測、舊腳本與待確認，並彙整仍待確認的項目 |
| III. 機密值與預設密碼 | 通過 | 通過 | 公開預設值可覆寫；結尾與每次登入都依目前的雜湊提醒（R7）；測試密碼隨機產生，不寫入 repo（R18） |
| IV. 公開 repo | 通過 | 通過 | 沒有第三方執行檔 |
| V. 以已發佈的版本取用 | 通過 | 通過 | 串接與函式檔都由 001 的入口取得，同一趟使用同一版本（R2） |
| VI. 驗證過才發佈 | 通過 | 通過 | 函式檔與案例定義納入指紋，改變就要重測（R2、R18） |
| VII. 明確的支援平台 | 通過 | 通過 | 只支援 001 的系統版本；不為無法驗證的虛擬化平台加入處理（R9）。實體機沒有實測環境，見下方風險 |
| VIII. 腳本的共同規矩 | 通過 | 通過 | 每支腳本自己補齊前置並讀回狀態；案例執行兩次並比較狀態；沒做的步驟寫「略過」 |
| IX. 外部下載固定版本並驗證 | 通過 | 通過 | 只用套件庫，由簽章保證；不沿用舊腳本自動補金鑰的做法（R17） |
| X. 實作語言 | 通過 | 通過 | 目標端都是 Bash，不使用 Python；`/etc/profile.d/` 的內容是 Bash 與 ash 共通的寫法。維護工具是 Python |

沒有需要說明理由的違反項目。

## Project Structure

### Documentation (this feature)

```text
specs/002-linux-system-settings/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── scripts.md           # 腳本、帶入值、輸出與下游的用法
│   └── test-cases.md        # 實測案例的格式與流程
└── tasks.md                 # 由 /speckit-tasks 產生
```

### Source Code (repository root)

```text
linux/
├── run.sh                   # 不修改
├── lib/
│   ├── common.sh、download.sh   # 不修改
│   ├── system.sh            # 執行環境、套件、寫檔、服務
│   ├── base.sh              # 登入訊息與 MKS 儀表板
│   ├── account.sh           # 預設密碼的判斷與提醒
│   └── ssh.sh               # SSH 設定與金鑰產生程式
├── alpine/                  # 每支都有成對的 .verify.sh；示範腳本不修改
│   ├── apk.sh、base.sh、baseline.sh、bigred.sh、boot-scripts.sh、network.sh
│   └── ssh.sh、sudo.sh、swap-off.sh、swap-on.sh、time.sh
└── ubuntu/
    ├── apt.sh、base.sh、baseline.sh、bigred.sh、boot-scripts.sh、cloud-init-remove.sh、locale.sh
    └── netplan.sh、network.sh、ssh.sh、sudo.sh、swap-off.sh、swap-on.sh、time.sh

cases/linux/<發行版>/        # 新增；<名稱>.json 與 <名稱>.setup.sh，不發佈

tools/
├── cases.py                 # 新增：讀取與檢查案例定義
├── scripts.py               # 函式檔的載入關係、擴充的指紋
├── check.py                 # library、cases 規則與前置腳本的檢查
├── judge.py                 # 案例的流程與判定
├── records.py               # 新增的原因文字
├── release.py               # 取出上一版的 cases/
├── selftest.py              # 有案例的示範
└── environments/            # 終端機、重開機、帶入值、VM 的背景執行與 guest agent 通道、容器的映像比較

tests/                       # 對應的單元測試與 fixtures/selftest/ 的案例
docs/scripts.md、linux/*/index.tsv   # 由 tools index 重新產生
README.md                    # 系統設定的用法與帶入密碼的方式
```

**Structure Decision**: 沿用 001 的結構。`linux/` 只增加既有種類的檔案，案例另放 `cases/`，與 `records/` 並列，所以發佈範圍不變。

## 實作順序的依據

1. 先擴充實測工具，再寫腳本：重開機與登入的行為沒有工具就無法驗證。沒有案例時的行為 MUST 先以現有測試與 001 的紀錄確認不變。
2. 接著是 `lib/system.sh` 與 `bigred`、`base`，其他腳本之後可各自進行。
3. `baseline` 最後，因為它串接全部腳本；任何一支改變都會讓它的紀錄失效。

## 風險與實作時要確認的事

| 項目 | 處理 |
|---|---|
| research 列出的六項待確認 | 在寫對應的腳本時先以實測確認 |
| 實體機沒有實測環境 | 與 VM 只差 guest agent 與儀表板；以單元測試確認環境的判斷，其餘由維護者在實體機確認 |
| VM 案例多，實測時間長 | 環境互不影響，可用 `--script` 分批並同時執行；數量依本機記憶體決定，每個 VM 使用 2 GB |
| 實測依賴外部的鏡射站、DNS 與校時伺服器 | 校時只確認設定與服務，不要求已同步；鏡射站無法連線時實測會失敗，重測即可 |
| 執行實測的 session 可能還沒有 `incus-admin` 群組權限 | 以 `sg incus-admin -c` 執行（實測可行），見 quickstart |
| 下游要改用新名稱，`infra` 也不能再直接於 `runcmd` 執行 | 用法寫在 [contracts/scripts.md](./contracts/scripts.md)，修改在下游各自的 repo 進行 |

## Complexity Tracking

沒有違反 constitution 的項目，不需填寫。
