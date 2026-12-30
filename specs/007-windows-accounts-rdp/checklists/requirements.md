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

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001、002 與 006 審查三次。第二次有 6 項不成立，原因是多人同時遠端桌面與
Windows 公開預設密碼還沒有決定；管理者決定後寫入規格，第三次審查 16 項都成立。
US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases。規格成立不代表做法已經實測，未實測的部分見最後一節。

### 管理者的決定

- **Windows 10／11**：採用 TermWrap，預設關閉，安裝前要確認授權風險。管理者知道微軟不允許並自行承擔。
- **Windows Server**：採用微軟的遠端桌面工作階段主機，預設關閉；不重設寬限期、不修改系統檔、不繞過 RDS 授權。
- **Windows 的公開預設密碼**：另訂 `Provision-2026`。
  - 14 個字元，含大寫、小寫、數字與符號，不含 `bigred`，符合微軟的密碼複雜性規則。
  - 沒有會被命令列特別解讀的符號，也不是常見的預設密碼字詞。
  - 它是公開值，不提供保護，仍依 FR-003 提醒更改。

### 先前不成立、修改後成立的項目

**Requirements are testable and unambiguous**：TermWrap 的版本、確認方式、失敗處理（FR-009 到 FR-012）與遠端桌面工作階段主機的設定
（FR-018 到 FR-020）都已寫明；Windows Server 以三個帳號判定，能與內建的兩個連線區分。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 對應情境 | FR | 對應情境 |
|---|---|---|---|
| 001 | US1-1、US1-3、US1-11 | 011 | US3-2 到 US3-4 |
| 002 | US1-1、US1-4、US1-11 | 012 | US3-6、US3-7、Edge |
| 003 | US1-1、US1-7 到 US1-9、US1-11 | 013 | US3-18 |
| 004 | US1-2、US1-10 | 014 | US4-1、US4-2 |
| 005 | US1-5、US1-6 | 015 | US1-5、US3-9、US3-16、US4-2、Edge |
| 006 | US2-4 到 US2-6 | 016 | US1-1、US1-12、US3-1 |
| 007 | US2-1 | 017 | US2-7、US3-2、US3-10、US3-11、US3-17 |
| 008 | US2-1 到 US2-3 | 018 | US3-11、US3-16、US3-17 |
| 009 | US3-2、US3-8 到 US3-10 | 019 | US3-12、US3-14、US3-15 |
| 010 | US3-5、US3-9 | 020 | US3-13、Edge |

FR-011 與 FR-020 的使用說明以文件內容核對。

**Edge cases are identified**：補上連線中斷、Windows 更新後失效、防毒事後移除檔案、沒有網域時的授權模式與寬限期已過。

**Scope is clearly bounded**：兩種做法各自適用的系統已寫明；「不包含」列出繞過 RDS 授權、改寫系統檔與其他遠端桌面角色。

**Dependencies and assumptions identified**：寫明授權、防毒與更新的風險，以及留給 plan 的項目。

### 原本成立的 10 項與判斷依據（修改後仍成立）

- 無實作細節（兩項）：TermWrap、遠端桌面工作階段主機與 `termsrv.dll` 是要安裝或不可更動的對象本身，且由管理者指定。
- 使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；必填章節完整；沒有 [NEEDS CLARIFICATION]。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-007 都可計數，並有對應的 FR。
- 主要流程：帳號、登入設定、多人遠端桌面與關機選項各有一個 User Story。

### 超出決定文字的內容

- 開啟旗標不算確認授權風險；確認要能事先帶入，否則與 006 的 FR-001「不需要人操作」矛盾。
- 授權模式與授權伺服器要一起帶入；沒有帶入的項目維持機器原本的設定。
- TermWrap 的前置元件同樣固定版本並比對校驗碼，依原則 IX。
- 不適用的 Windows 版本以「確實拒絕」作為驗證結果，讓四個版本都有結果。
- 刪除原本的更新指令：TermWrap 不使用另外的相容設定檔，換版由新的 provision 版本處理。

### 與 constitution 和其他規格的一致性

- constitution、001、002：沒有發現矛盾。公開預設值與 Ubuntu 不同，但 002 沒有要求兩者相同，提醒規則一致。
- 006 的「不包含」寫「以修改 `termsrv.dll` 開放多人同時遠端桌面的功能（`RDPMultiSession`）」，沒有分辨磁碟上的檔案與記憶體。
  TermWrap 不改寫檔案，也不是 `RDPMultiSession`，所以不直接矛盾；建議 006 改成「改寫磁碟上的 `termsrv.dll`」以免誤解。

### 待實測確認

- TermWrap 在支援的 Windows 10／11 版本能否運作、是否被 Defender 攔截，以及失敗後能否自動回到原狀。
- 遠端桌面工作階段主機的授權設定在 Server 2022 與 2025 的行為。
- 四個版本能否以公開預設密碼建立 `bigred`。
- 映像、磁碟、授權與工具的前置條件見 006 的「實機驗證可行性」。
