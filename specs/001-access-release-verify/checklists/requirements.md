# Specification Quality Checklist: 取用、發佈與驗證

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

2026-12-29 逐項對照 `spec.md` 審查兩次。第一次有 4 項不成立；維護者採用全部 12 項建議修改（S1 到 S12）並寫入規格後，
第二次審查 16 項都成立。US2-3 表示 User Story 2 的第 3 個驗收情境。

### 第一次不成立、修改後成立的項目

**Requirements are testable and unambiguous**

- FR-010 列明離線檢查的範圍；FR-012 定義自我檢查要確認什麼，以及不需要網路、容器或 VM。
- FR-014 改由腳本自己標示是否供映像建置使用；FR-018 定義何時是略過、何時是失敗。
- FR-023 寫明版本號與是否不相容由維護者指定，以及發佈步驟拒絕的條件。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 對應情境 | FR | 對應情境 |
|---|---|---|---|
| 001 | US1-1、US1-4 | 014 | US2-1、US2-3、US2-8 |
| 002 | US1-1 到 US1-3 | 015 | US2-3 |
| 003 | US1-1、US1-5 | 016 | US2-3、US2-4 |
| 004 | US1-1、US1-2 | 017 | US2-6、US2-12 |
| 005 | Linux：US1-1 到 US1-5；Windows：006 的 US3-5 到 US3-7 | 018 | US2-10、US2-11、US3-4 |
| 006 | US4-1 | 019 | US2-13 |
| 007 | Linux：US4-2 到 US4-4；Windows：006 的 US3-8 到 US3-10 | 020 | US3-1 |
| 008 | US5-1 | 021 | US3-2 到 US3-4 |
| 009 | US5-2、US5-3 | 022 | US3-5、US3-6 |
| 010 | US2-1、US2-7 | 023 | US3-7、US3-8 |
| 011 | US2-1、US2-2 | 024 | US3-5 |
| 012 | US2-9 | 025 | US1-6 |
| 013 | US2-3、US2-5 | | |

- US3-8（版本號不大於上一版）是配合 FR-023 的拒絕條件補上的，不在 S9 的建議文字內。
- FR-023 的「七個功能完成後發 1.0.0」由維護者指定版本號時判斷，發佈步驟不檢查。

**Scope is clearly bounded**

- FR-005 與 FR-007 寫明本功能交付規則與 Linux 的實作，Windows 的實作與驗收屬於 006，與「不包含」一致。

### 原本成立的 12 項與判斷依據（修改後仍成立）

- 無實作細節（兩項）：GitHub 是 constitution 原則 IV 的既定條件；git hook、gitleaks 與 Taskfile 只出現在「不包含」。
- 使用者價值：每個 User Story 都說明誰需要它與優先順序的理由。
- 非技術讀者：以 spec 定義的三種使用者（維護者、下游、手動執行的人）能讀懂為準；對完全沒有技術背景的人並不成立。
- 必填章節完整；沒有 [NEEDS CLARIFICATION]。FR-006、FR-008、FR-019 的「待確認」指舊專案沒有驗證依據，不是需求未定。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-006 都是可計數的結果，並各有對應的 FR。
- Edge Cases：涵蓋版本不存在、無法連網、下載中斷、第一次發佈、逾時與中止。
- 依賴與假設：列出待確認項目、留給 plan 的決定、本機所需能力與前後依賴。
- 主要流程：取用、驗證、發佈、整組下載與查詢各有一個 User Story。
