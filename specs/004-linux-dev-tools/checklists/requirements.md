# Specification Quality Checklist: Linux 開發工具

**Purpose**: 進入規劃前，確認規格完整且品質足夠
**Created**: 2026-12-29
**Feature**: [spec.md](../spec.md)

## Content Quality

- [x] No implementation details (languages, frameworks, APIs)
- [x] Focused on user value and business needs
- [x] Written for non-technical stakeholders
- [x] All mandatory sections completed

## Requirement Completeness

- [x] No [NEEDS CLARIFICATION] markers remain
- [ ] Requirements are testable and unambiguous
- [x] Success criteria are measurable
- [x] Success criteria are technology-agnostic (no implementation details)
- [ ] All acceptance scenarios are defined
- [ ] Edge cases are identified
- [x] Scope is clearly bounded
- [ ] Dependencies and assumptions identified

## Feature Readiness

- [ ] All functional requirements have clear acceptance criteria
- [ ] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001 與 002 審查：10 項成立，6 項不成立。先前的勾選是腳本一次打勾，
不是審查結果，以這次為準。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases；R 開頭的建議會改變或新增規則，
D 開頭的只補清楚定義或情境。建議都還沒有寫入 `spec.md`。標「查證」的是 2026-12-30 查詢上游得到的結果，「舊專案」指重生前的腳本。

### 不成立的項目

**Requirements are testable and unambiguous**

- FR-004：OpenJDK 8 與 11 同時安裝時，哪一個是預設的 `java` 沒有規則（R2）。
- FR-008：「別名」在非互動的 shell 不生效；「全系統 pip 設定」沒有內容，也沒有說明能否直接安裝到系統（R3、D2）。
- FR-009：「所需的建置工具與開發函式庫」只列出 maven 與 ant，無法逐項驗證（D3）。
- FR-003、FR-012：npm 安裝算套件庫還是直接下載，沒有說明（D4）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 判斷 | 缺什麼 | 建議 |
|---|---|---|---|
| 001 | 有（US1-1） | | |
| 002 | 有（US1-1） | | |
| 003 | 有（US1-2） | 定義問題見上 | D4 |
| 004 | 部分 | US1-3 只確認可執行，沒有兩版並存 | R2 |
| 005 | 有（US1-3） | 上游已停止提供 | R1 |
| 006 | 有（US1-3） | 沒有建置映像的情境 | D1 |
| 007 | 有（US2-1） | | |
| 008 | 部分 | US2-2 沒有寫安裝含 C 擴充的套件（只在 Independent Test） | R3、D2 |
| 009 | 部分 | US2-3 沒有清單 | D3 |
| 010 | 部分 | 兩邊同版只有 Node.js 的情境；呼叫端覆寫只在 Edge | D5 |
| 011 | 有（US3-1、US3-2） | | |
| 012 | 部分 | 校驗碼不符只在 Edge | D5 |

**User scenarios cover primary flows**

- US1 說明 `images` 會取用 go-task，但沒有建置映像的情境（D1）。

**Edge cases are identified**

- 沒有涵蓋：兩版 OpenJDK 並存（R2）、機器已有其他來源或別的主版的 Node.js（D6）、系統 Python 拒絕直接安裝套件（R3）。

**Dependencies and assumptions identified**

- FR-005 假設 MinIO Client 仍可取得，但上游已封存（R1）。
- 「沒有要留給 plan 的項目」不正確：Node.js 主版與 Hadoop 套件清單由 plan 決定（D7）。

### 成立的項目與判斷依據

- 無實作細節（兩項）：各工具名稱是要安裝的對象本身。使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；必填章節完整；
  沒有 [NEEDS CLARIFICATION]。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-004 都可計數，並有對應的 FR。
- 範圍：哪些只在 Ubuntu 提供有明確分組。

### 與 constitution 和其他規格的一致性

- **MinIO Client**：查證 `minio/mc` 已封存，`dl.min.io` 的下載回應 410，並說明不再提供安全更新。GitHub 的最後一版
  `RELEASE.2025-08-13T08-35-41Z` 仍可下載；Alpine 3.25 也有以同一版重新建置的 `minio-client`。舊專案的下載網址在 `dl.min.io`，不能沿用。
- **Node.js 主版**：查證 Alpine 3.25 只提供 26，它在 2026-10-28 成為長期支援版，主要支援到 2027-10-27；Ubuntu 三個版本的套件庫是
  12、18、22，都不相同，所以 Ubuntu 要用 NodeSource，它已有 26。FR-002 可以達成，且主版只能是 26。
- 查證 OpenJDK 8 與 11 在三個 Ubuntu 版本與 Alpine 3.25 都有套件，FR-004 可以達成。
- 001 FR-025 與入口已會拒絕發行版不符的腳本，符合「在 Alpine 執行只有 Ubuntu 的項目」的 Edge。

### 建議修改：會改變或新增規則（待維護者決定）

- **R1（FR-005）** 建議刪除 FR-005 與 US1-3 的 MinIO Client，並在「不包含」寫明「MinIO Client：上游已封存，不再有安全更新」。
  若仍要保留：「MUST 固定在上游最後一版，並在執行結尾說明上游已停止維護。」
- **R2（FR-004）** 補上：「兩版 MUST 可並存。主機沒有預設的 `java` 時使用這次安裝的版本；已有預設時 MUST NOT 更動，並說明目前的預設。」
- **R3（FR-008）** 補上：「MUST 保留系統 Python 的套件保護，不允許直接安裝到系統；MUST 提供建立虛擬環境所需的套件。」
  US2-2 加上「在虛擬環境中可安裝含 C 擴充的套件」。

### 建議修改：只補清楚定義或情境

- **D1（US1 新增情境）** 「**Given** 正在建置 Alpine 映像，**When** 安裝 go-task，**Then** 工具與補全已就位，整體回報成功。」
- **D2（FR-008）** 「`python` 與 `pip` MUST 是任何 shell 都能執行的命令，不只是互動 shell 的別名；全系統 pip 設定指連線逾時與套件索引網址。」
  後半是舊專案的內容。
- **D3（FR-009）** 「套件清單由 plan 列出，驗證時逐項確認。」舊專案的清單可作起點。
- **D4（FR-003、FR-012）** 「Gemini CLI MUST 固定版本並比對校驗碼；以 npm 安裝時，相依套件也 MUST 固定。」
- **D5（US3 新增情境）** 「同一版 provision 在兩個發行版安裝的 go-task 版本相同」；「校驗碼不符時停止並回報失敗，原有的安裝不變」。
- **D6（Edge）** 「已有別的主版的 Node.js：換成目標主版並寫明原本的版本。」這是 FR-011 的套用。
- **D7（Assumptions）** 「留給 plan 的項目：Node.js 主版（MUST 是 Alpine 穩定版提供的主版）、Hadoop 建置套件清單、第三方套件庫的簽章金鑰。」

### 建議的 plan-input.md 項目

- [constraint] Node.js 主版以 Alpine 穩定版提供的為準（目前是 26），Ubuntu 使用提供同一主版的上游套件庫
- [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對；不執行上游的安裝腳本
- [constraint] 維護工具只用 Python 標準函式庫
- [not-a-constraint] go-task 由 images 在 Alpine 建置時取用，要標示供映像建置使用
- [not-a-constraint] Gemini CLI 的 GitHub Release 有 `gemini-cli-bundle.zip`，可能避開固定 npm 相依套件的問題；能否獨立執行待確認
- [not-a-constraint] 舊專案以 NodeSource 的安裝腳本設定來源，且主版是 22，兩者都不能沿用
