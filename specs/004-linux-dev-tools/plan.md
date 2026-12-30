# Implementation Plan: Linux 開發工具

**Branch**: `004-linux-dev-tools` | **Date**: 2026-12-30 | **Spec**: [spec.md](./spec.md)

**Note**: This template is filled in by the `/speckit-plan` command; its definition describes the execution workflow.

## Summary

安裝程式語言執行環境與開發工具，Alpine 5 支、Ubuntu 8 支腳本。

- **Node.js**：主版 26。Alpine 用穩定版套件庫；Ubuntu 用 NodeSource 的套件庫，金鑰比對固定的指紋，不執行上游的安裝腳本。
- **固定版本的工具**：go-task、Gemini CLI 與 Go 的版本與校驗碼只寫在 `linux/lib/dev-tools.sh`。Gemini CLI 用上游的單一壓縮檔，不需要固定 npm 相依套件。
- **由套件庫安裝**：OpenJDK 11 與 8、Python 3、Hadoop 建置工具。安裝另一版 OpenJDK 前先固定既有的預設 `java`。

不修改 `linux/run.sh`、既有的 `linux/lib/` 與 `tools/`，所以 001 到 003 的紀錄維持有效。
技術決定、實測結果與 `plan-input.md` 的逐項對照見 [research.md](./research.md)。

## Technical Context

**Language/Version**: 目標機器：Bash 5；維護工具：Python 3.12 以上，以 uv 執行

**Primary Dependencies**: Python 只用標準函式庫。目標機器使用發行版套件庫、NodeSource 套件庫（只有 Ubuntu），以及三個固定版本的直接下載。
維護者的機器沒有新增外部命令

**Storage**: 檔案。目標機器上的檔案見 [data-model.md](./data-model.md#目標機器上的檔案)；案例與紀錄沿用 `cases/`、`records/`

**Testing**: `uv run python -m unittest discover -s tests -t .`（單元與本機整合測試；三層實測另以 `tools test` 執行）

**Target Platform**: x86-64 的 Alpine 3.25 與 Ubuntu 22.04、24.04、26.04；維護工具：Linux，單元測試也可在 Windows 執行

**Project Type**: 腳本庫加上維護用的命令列工具

**Performance Goals**: spec 沒有效能要求。套件管理的等待時限沿用 002 的 600 秒

**Constraints**: 第三方金鑰固定指紋；不執行上游的安裝腳本；比對通過前不更動原有的安裝；更換後不留備份；
001 的發佈範圍、002 的案例格式與既有紀錄不變；維護工具沒有第三方依賴

**Scale/Scope**: 13 支腳本與成對的驗證腳本、3 個新的共用函式檔、每支腳本的案例定義與對應的單元測試

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| 原則 | Phase 0 前 | Phase 1 後 | 依據 |
|---|---|---|---|
| I. 文件語言 | 通過 | 通過 | 文件使用繁體中文，規範詞保留英文 |
| II. 內容有依據 | 通過 | 通過 | research 區分實測、查證與舊腳本，並列出待確認的項目 |
| III. 機密值與預設密碼 | 通過 | 通過 | 沒有密碼或機密值；Gemini CLI 的憑證由使用者自己處理 |
| IV. 公開 repo | 通過 | 通過 | 執行檔都在執行當下從上游下載 |
| V. 以已發佈的版本取用 | 通過 | 通過 | 串接與函式檔都由 001 的入口取得，同一趟使用同一版本 |
| VI. 驗證過才發佈 | 通過 | 通過 | 新的函式檔與案例依 002 的規則納入指紋（R2、R11） |
| VII. 明確的支援平台 | 通過 | 通過 | 只支援 001 的四個系統版本；只屬於 Ubuntu 的腳本在 Alpine 由入口拒絕 |
| VIII. 腳本的共同規矩 | 通過 | 通過 | 自己補齊前置（含 Hadoop 的 JDK）、先判斷再改動、讀回狀態；沒做事時寫「略過」 |
| IX. 外部下載固定版本並驗證 | 通過 | 通過 | 三個下載都固定版本與 SHA-256；第三方金鑰比對指紋（R4、R11）。沒有新的例外 |
| X. 實作語言 | 通過 | 通過 | 目標端是 Bash；`/etc/profile.d/` 是系統規定的 sh 寫法，內嵌在 `.sh`。單元測試是 Python |

沒有需要說明理由的違反項目。

## Project Structure

### Documentation (this feature)

```text
specs/004-linux-dev-tools/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── scripts.md           # 腳本、輸出、使用限制與案例的寫法
└── tasks.md                 # 由 /speckit-tasks 產生
```

### Source Code (repository root)

```text
linux/
├── run.sh                   # 不修改
├── lib/                     # 既有檔案不修改
│   ├── dev-tools.sh         # 新增：固定版本的表、下載比對與取代
│   ├── nodejs.sh            # 新增：主版、動作判斷、金鑰比對、npm 設定
│   └── java.sh              # 新增：保留預設的 java
├── alpine/                  # 每支都有成對的 .verify.sh
│   └── nodejs.sh、gemini-cli.sh、openjdk-11.sh、openjdk-8.sh、go-task.sh
└── ubuntu/
    ├── nodejs.sh、gemini-cli.sh、openjdk-11.sh、openjdk-8.sh、go-task.sh
    └── go.sh、python3.sh、hadoop-build.sh

cases/linux/<發行版>/        # 每支腳本的案例與前置腳本

tests/
├── test_dev_tools_lib.py    # 新增：工具表、下載比對與取代
├── test_nodejs_lib.py       # 新增：動作判斷與金鑰比對
└── test_java_lib.py         # 新增：讀取與固定預設的 java

docs/scripts.md、linux/*/index.tsv   # 由 tools index 重新產生
README.md                    # 開發工具腳本的用法與限制
```

**Structure Decision**: 沿用 001 到 003 的結構，只增加既有種類的檔案，所以發佈範圍不變；`tools/` 不需修改。

## 實作順序的依據

1. 三個函式檔互不相依，可同時進行，各自先完成單元測試。
2. `python3` 不需要新的函式檔，可先獨立進行。
3. `lib/dev-tools.sh` 完成後可寫 `go-task` 與 `go`；`gemini-cli` 另需 `nodejs` 完成。
4. `lib/java.sh` 完成後可寫 `openjdk-11` 與 `openjdk-8`；`hadoop-build` 在 `openjdk-8` 之後。

## 風險與實作時要確認的事

| 項目 | 處理 |
|---|---|
| Alpine 新的穩定版改用別的 Node.js 主版 | 支援新的 Alpine 時一併修改 `PROVISION_NODEJS_MAJOR`；套件庫沒有該主版時安裝會失敗，不會裝成別的主版 |
| NodeSource 更換簽章金鑰 | 腳本會停止，由維護者確認後更新指紋（R4） |
| Gemini CLI 之後的壓縮檔需要外部套件或會自動更新 | 每次升級都由實測與 `package.json` 的檢查發現（R5） |
| 改一個固定版本就要重測 `go-task`、`gemini-cli`、`go` | 接受的代價（R2） |
| Hadoop 建置工具有數百個套件，安裝時間長 | 其他狀態的案例只在容器執行；VM 只驗證全新安裝，必要時調高 `--timeout` |
| Alpine 3.22 的套件庫被移除，別的主版的案例會失敗 | 改用當時仍存在的舊版套件庫；案例定義改變後依規則重測 |
| VM 與系統容器尚未測過 | 寫每支腳本時以宣告的三種環境實測 |

## Complexity Tracking

沒有違反 constitution 的項目，不需填寫。
