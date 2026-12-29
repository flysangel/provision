# Implementation Plan: 取用、發佈與驗證

**Branch**: `001-access-release-verify` | **Date**: 2026-12-29 | **Spec**: [spec.md](./spec.md)

**Note**: This template is filled in by the `/speckit-plan` command; its definition describes the execution workflow.

## Summary

任何人不需登入，就能以指定或最新的已發佈版本執行單支腳本或下載整組；維護者能在三種環境驗證腳本，並在紀錄齊全時才發佈。

做法分成兩部分：

- **目標機器**：一支 POSIX sh 入口 `linux/run.sh` 檢查平台、補裝 bash 與 curl、決定一次版本，再取得並校驗 Bash 腳本後執行。
  版本以 GitHub Release 為準。
- **維護者的機器**：只用標準函式庫的 Python 工具 `tools/`，提供離線檢查、自我檢查、三層實測、受影響腳本的計算、
  紀錄核對與發佈。紀錄綁定內容指紋，腳本一改就失效。

技術決定與理由見 [research.md](./research.md)，包含 `plan-input.md` 的逐項對照。

## Technical Context

**Language/Version**: 目標機器：POSIX sh（只有入口）與 Bash 5；維護工具：Python 3.12 以上，以 uv 執行

**Primary Dependencies**: Python 只用標準函式庫。外部命令：ShellCheck 0.11.0、shfmt 3.8.0、git、gh；實測用 Podman、Incus、QEMU 與 KVM

**Storage**: 檔案。實測紀錄是 `records/` 的 JSON，索引是 TSV

**Testing**: `uv run python -m unittest discover -s tests -t .`（單元與本機整合測試；三層實測另以 `tools test` 執行）

**Target Platform**: 目標機器：x86-64 的 Alpine 3.25 與 Ubuntu 22.04、24.04、26.04；維護工具：Linux，單元測試也可在 Windows 執行

**Project Type**: 腳本庫加上維護用的命令列工具

**Performance Goals**: spec 沒有效能要求；離線檢查與單元測試以可在每次推送時執行為準

**Constraints**: 目標機器不需 Python 或 uv；不支援的平台在改動系統前拒絕；自我檢查不需網路、容器或 VM；
repo 公開，不放機密值與第三方執行檔

**Scale/Scope**: 本功能交付入口、兩個共用函式檔、4 支示範腳本與維護工具；之後的功能會加入更多腳本（數量未定）

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| 原則 | Phase 0 前 | Phase 1 後 | 依據 |
|---|---|---|---|
| I. 文件語言 | 通過 | 通過 | 文件與輸出使用繁體中文 |
| II. 內容有依據 | 通過 | 通過 | research 區分實測與待確認 |
| III. 機密值與預設密碼 | 通過 | 通過 | 入口不印出參數；紀錄不含本機資訊；本功能沒有預設密碼 |
| IV. 公開 repo | 通過 | 通過 | 匿名取用；repo 不放第三方執行檔 |
| V. 以已發佈的版本取用 | 通過 | 通過 | 以 Release 與它的 `SHA256SUMS` 為準；一趟只決定一次（R1 到 R5） |
| VI. 驗證過才發佈 | 通過 | 通過 | 發佈步驟核對離線檢查與指紋相符的紀錄（R15 到 R17） |
| VII. 明確的支援平台 | 通過 | 通過 | 入口第一步就檢查平台；新增版本會要求全部重測 |
| VIII. 腳本的共同規矩 | 通過 | 通過 | 離線檢查與執行兩次的實測共同確認 |
| IX. 外部下載固定版本並驗證 | 通過 | 通過（一項例外） | 容器與 VM 映像都釘住。Incus 映像來源只保留最近的組建，屬於原則 IX 允許的例外，列入 `docs/download-exceptions.md`（R9） |
| X. 實作語言 | 通過 | 通過 | sh 只用於共用入口，其餘目標端是 Bash；維護工具是 Python 與 uv |

沒有需要說明理由的違反項目。

## Project Structure

### Documentation (this feature)

```text
specs/001-access-release-verify/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   ├── access-cli.md        # 取用入口
│   ├── script-contract.md   # 腳本與驗證腳本的約定
│   ├── tools-cli.md         # 維護工具
│   └── shared-cases.md      # 與 006 共用的規則與案例
└── tasks.md                 # 由 /speckit-tasks 產生
```

### Source Code (repository root)

```text
linux/
├── run.sh                   # POSIX sh 共用入口，含支援的系統版本清單
├── lib/
│   ├── common.sh            # 腳本共用函式
│   └── download.sh          # 下載整組
├── alpine/
│   ├── index.tsv            # 產生的索引
│   ├── demo-base.sh
│   ├── demo-base.verify.sh
│   ├── demo-chain.sh
│   └── demo-chain.verify.sh
└── ubuntu/                  # 與 alpine/ 相同的結構

tools/
├── __main__.py              # 命令列
├── scripts.py               # 讀取宣告、串接關係與內容指紋
├── check.py                 # 離線檢查
├── selftest.py              # 自我檢查
├── judge.py                 # 實測流程與判定
├── environments/            # container、system_container、vm 與自我檢查用的本機版本
├── records.py               # 讀寫與核對紀錄
├── release.py               # 受影響的腳本、版本檢查、說明與發佈
├── index.py                 # 索引與清單
├── doctor.py                # 環境檢查
└── platforms.json           # 每個系統版本的實測映像

tests/
├── __init__.py
├── test_*.py
├── cases/                   # version-rules.json、set-refresh.json
└── fixtures/selftest/       # 已知結果的示範案例

records/linux/               # 實測紀錄
docs/
├── scripts.md               # 產生的清單
└── download-exceptions.md   # 原則 IX 的例外
.github/workflows/check.yml  # 每次推送執行離線檢查
.gitattributes               # 腳本固定使用 LF
README.md                    # 取用方式與維護指令
pyproject.toml、uv.lock      # 沒有任何依賴
```

**Structure Decision**: 目標機器的檔案集中在 `linux/`，006 之後加入同層的 `windows/`；維護工具在 `tools/`，兩者不互相載入。
下載的整組保留 `linux/` 內的相對結構，同一支腳本在 repo、暫存目錄與下載的整組中都能執行。

## 風險與實作時要確認的事

| 項目 | 處理 |
|---|---|
| 維護者的機器沒有 Incus，系統容器層沒有實際執行過 | 由維護者先安裝；工具只提示，不安裝。安裝前該層的結果是失敗，也無法發佈宣告該環境的腳本 |
| 三個 Ubuntu 雲端映像沒有實際開機 | 實作 VM 層時先確認 |
| US1、US4 的 GitHub 取用驗收需要真正的發佈版 | 發佈前以本機 HTTP 伺服器測試；發佈由維護者執行，之後依 quickstart 第 4、5 節驗收 |
| 修改入口或 `lib/common.sh` 會要求重測全部腳本 | 接受；下載整組的邏輯獨立成檔，減少不必要的重測 |

## Complexity Tracking

沒有違反 constitution 的項目，不需填寫。
