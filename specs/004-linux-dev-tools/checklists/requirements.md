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
- [x] Requirements are testable and unambiguous
- [x] Success criteria are measurable
- [x] Success criteria are technology-agnostic (no implementation details)
- [x] All acceptance scenarios are defined
- [x] Edge cases are identified
- [x] Scope is clearly bounded
- [x] Dependencies and assumptions identified

## Feature Readiness

- [x] All functional requirements have clear acceptance criteria
- [x] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001 與 002 審查兩次。第一次有 6 項不成立；維護者採用全部建議（R1 到 R3、D1 到 D7）並寫入規格後，
第二次審查 16 項都成立。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases。
刪除 MinIO Client 後，原本的 FR-006 到 FR-012 改為 FR-005 到 FR-011。

### 先前不成立、修改後成立的項目

**Requirements are testable and unambiguous**：已寫明兩版 OpenJDK 並存（FR-004）、`python` 與 `pip` 的形式、pip 設定的內容與套件保護（FR-007）、
Hadoop 清單的決定方式（FR-008），以及 npm 相依套件的處理（FR-003）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 對應情境 | FR | 對應情境 |
|---|---|---|---|
| 001 | US1-1 | 007 | US2-2、US2-4、Edge |
| 002 | US1-1 | 008 | US2-3 |
| 003 | US1-2、US1-6 | 009 | US1-6、Edge |
| 004 | US1-3、US1-4 | 010 | US3-1、US3-2 |
| 005 | US1-3、US1-5 | 011 | US3-3、Edge |
| 006 | US2-1 | | |

**User scenarios cover primary flows**：US1-5 涵蓋 `images` 在 Alpine 建置映像時安裝 go-task。

**Edge cases are identified**：補上別的主版的 Node.js；兩版 OpenJDK 與直接安裝到系統由 US1-4、US2-4 涵蓋。

**Dependencies and assumptions identified**：移除已無法取得更新的 MinIO Client，寫明 Node.js 主版的條件與留給 plan 的項目。

### 原本成立的 10 項與判斷依據（修改後仍成立）

- 無實作細節（兩項）：各工具名稱是要安裝的對象本身。
- 使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；必填章節完整；沒有 [NEEDS CLARIFICATION]。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-004 都可計數，並有對應的 FR。
- 範圍：只在 Ubuntu 提供的項目有明確分組，並寫明不包含 MinIO Client。

### 超出建議文字的內容

- 為 R3 加上 US2-4（在虛擬環境以外安裝會被拒絕），沒有新增規則。

### 與 constitution 和其他規格的一致性

- constitution、001、002、003、005、006：沒有發現矛盾。
- 2026-12-30 查證：Alpine 3.25 只提供 Node.js 26，主要支援到 2027-10-27；Ubuntu 三個版本的套件庫都沒有 26，NodeSource 有。
  OpenJDK 8 與 11 在 Alpine 3.25 與三個 Ubuntu 版本都有套件。
- 待實測確認：Ubuntu 22.04 的系統 Python 可能沒有內建的套件保護，要另外達成 FR-007。
