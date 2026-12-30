# Specification Quality Checklist: Windows 帳號、遠端桌面與登入設定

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
- [ ] Scope is clearly bounded
- [ ] Dependencies and assumptions identified

## Feature Readiness

- [ ] All functional requirements have clear acceptance criteria
- [x] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001、002 與 006 審查兩次。維護者採用 R1 到 R4 與 D1、D2、D5 到 D7 並寫入規格；
第二次審查 10 項成立，6 項不成立，原因都是**等待管理者決定**。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases。

等待決定的有兩件：

1. **多人同時遠端桌面**：管理者需要這個功能，但不採用 2017 年的 RDP Wrapper 主程式。US3、FR-009 到 FR-013、SC-005 與相關 Edge 維持原文。
2. **Windows 的公開預設密碼**：002 的公開預設值與帳號名稱相同，啟用密碼複雜性規則時不會通過，不符合 FR-003 的要求。
   微軟文件寫獨立伺服器與用戶端預設停用該規則、網域成員伺服器預設啟用；四個版本的實際預設待實測確認。
   Windows 是否改用另一個值，由管理者決定。

### 不成立的項目（等待管理者決定）

| 項目 | 等待決定的內容 |
|---|---|
| Requirements are testable and unambiguous | FR-009 到 FR-013 的對象已不採用；US3-2 以兩個帳號判定，在 Windows Server 上無法證明功能有作用 |
| All acceptance scenarios are defined | US3 的情境要依替代方案重寫 |
| Edge cases are identified | 防毒攔截、授權與 Windows 更新後失效要依替代方案補上 |
| Scope is clearly bounded | 哪些 Windows 版本提供多人同時連線未定；「不包含」是否排除只在記憶體中修改的做法未定 |
| Dependencies and assumptions identified | 替代方案的授權與來源、Windows 的公開預設密碼未定 |
| All functional requirements have clear acceptance criteria | FR-009 到 FR-013（見下表） |

### 功能需求與情境的對應

| FR | 對應情境 | FR | 對應情境 |
|---|---|---|---|
| 001 | US1-1、US1-3、US1-11 | 010 | 等待決定，Edge |
| 002 | US1-1、US1-4、US1-11 | 011 | 等待決定，US3-2、US3-3 |
| 003 | US1-1、US1-7 到 US1-9、US1-11 | 012 | 等待決定，沒有情境 |
| 004 | US1-2、US1-10 | 013 | 等待決定，US3-4 |
| 005 | US1-5、US1-6 | 014 | US4-1、US4-2 |
| 006 | US2-4 到 US2-6 | 015 | US1-5、US4-2、Edge |
| 007 | US2-1 | 016 | US1-1、US1-12 |
| 008 | US2-1 到 US2-3 | 017 | US2-7 |
| 009 | 等待決定，US3-1、US3-2、US3-5 | | |

與第 9 項無關的 12 條 FR 都有對應情境，先前指出的定義問題都已補上。

### 成立的 10 項與判斷依據

- 無實作細節（兩項）；使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；必填章節完整。
- 沒有 [NEEDS CLARIFICATION]：FR-012、FR-013 的「待確認」指舊專案沒有驗證依據；等待決定的項目寫在 Assumptions。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都可計數，並有對應的 FR；SC-005 要隨替代方案重寫。
- 主要流程：帳號、登入設定、多人遠端桌面與關機選項各有一個 User Story。

### 尚未寫入的建議

- 先前的 R5、D3、D4 與 RDP Wrapper 有關，等替代方案決定後一起處理。

### 超出建議文字的內容

- 還原兩次或從未套用就還原時略過（Edge），是 FR-015 沿用 006 規則的結果。
- Assumptions 寫明等待決定的範圍，避免依原文實作。

### 與 constitution 和其他規格的一致性

- 提醒規則已與 002 的 FR-007、FR-008 一致，還原規則已與 006 的 FR-015、FR-016 一致。
- 除了上面兩件等待決定的事，沒有發現新的矛盾。

### 實機驗證可行性

映像、磁碟、授權與工具見 006 的同名章節。遠端桌面用戶端 FreeRDP 要等管理者同意後安裝。
