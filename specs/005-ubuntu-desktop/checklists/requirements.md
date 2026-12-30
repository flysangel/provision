# Specification Quality Checklist: Ubuntu 桌面環境與桌面軟體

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

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001 與 002 審查三次。第一次有 6 項不成立；維護者採用全部建議（R1 到 R3、D1 到 D8）並寫入規格後，
第二次審查 16 項都成立。管理者確認清單並寫入規格後，第三次審查 16 項仍成立。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases。

### 先前不成立、修改後成立的項目

**Requirements are testable and unambiguous**：已寫明預設的遠端桌面使用者（FR-004）、密碼規則與圖形桌面的提醒（FR-005）、
各清單的確定內容（FR-010、FR-011、FR-013）、IntelliJ IDEA 的來源（FR-014），以及受管原則的範圍（FR-016）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 對應情境 | FR | 對應情境 |
|---|---|---|---|
| 001 | US1-1 | 011 | US3-1、US3-7 |
| 002 | US1-1、US1-8、Edge | 012 | US3-5、US3-6 |
| 003 | US1-1 | 013 | US3-1 到 US3-3、US3-7 |
| 004 | US1-2、US1-3、Edge | 014 | US3-1 |
| 005 | US1-3 到 US1-7 | 015 | US3-1、US3-8 |
| 006 | US2-1 | 016 | US3-2 到 US3-4、US3-9 |
| 007 | US2-1、US2-2 | 017 | US3-10 |
| 008 | US2-3 | 018 | US3-12 |
| 009 | US2-4 | 019 | US3-11 |
| 010 | US1-1 | | |

**User scenarios cover primary flows**：US1-8 涵蓋 `images` 建置遠端桌面映像。

**Edge cases are identified**：補上不可使用的使用者名稱與套用 netplan 後的網路中斷。

**Dependencies and assumptions identified**：寫明 `bigred` 的關係、公開預設密碼的已知風險與留給 plan 的項目。

### 原本成立的 10 項與判斷依據（修改後仍成立）

- 無實作細節（兩項）：LXQt、fcitx5、Chrome 等是要安裝的對象本身；「確定的清單」的識別碼是管理者確認的內容，也是驗證時逐項核對的依據。
- 使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；必填章節完整；沒有 [NEEDS CLARIFICATION]。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都可計數，並有對應的 FR。
- 範圍：只限 Ubuntu，軟體逐項列出。

### 超出建議文字的內容

- 為 R1、R2 加上「兩個帳號的密碼可分別帶入」與 US1-7；Assumptions 寫明遠端桌面的公開預設密碼風險。都是既有規則的結果。
- 確定清單後，FR-018 的例子加上 Chrome 與 VS Code 的擴充功能：它們會自動更新、無法固定版本，依原則 IX 要列入例外清單。
- 系統上沒有的捷徑視為已隱藏，讓各 Ubuntu 版本的判定一致。

### 與 constitution 和其他規格的一致性

- constitution、001 到 004、006：沒有發現矛盾。
- FR-018 以 Chrome 為例。從 Google 的簽章套件庫安裝時，原則 IX 不要求列為例外；多列不違反原則，所以沒有修改。
- 2026-12-30 查證：xrdp、LXQt、XFCE、fcitx5-chewing、gpicview、VLC 與 LibreOffice 在三個 Ubuntu 版本都有套件。
- 待實測確認：Ubuntu 26.04 能否以 xrdp 登入；IntelliJ IDEA 開放原始碼版是否等同原本的 Community。
- `exiasr.hadolint` 需要 003 的 hadolint，但沒有它只是不顯示檢查結果，所以 005 不依賴 003。
