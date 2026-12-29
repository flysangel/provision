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

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001 與 002 審查：10 項成立，6 項不成立。先前的勾選是腳本一次打勾，
不是審查結果，以這次為準。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases；R 開頭的建議會改變或新增規則，
D 開頭的只補清楚定義或情境。建議都還沒有寫入 `spec.md`。標「查證」的是 2026-12-30 查詢上游得到的結果，「舊專案」指重生前的腳本。

### 不成立的項目

**Requirements are testable and unambiguous**

- FR-001、FR-002：呼叫端提供清單時是否仍建立 `bigred`、多個帳號的密碼怎麼分別帶入，都沒有寫（D1）。
- FR-003：帶入的密碼等於預設值時是否提醒、「登入」包含哪些方式都沒有寫（R1）。
- FR-005：刪除帳號時是否刪除使用者的檔案、會不會刪掉最後一個管理帳號，都沒有寫（R2）。
- FR-009：US3-2 以兩個帳號同時連線判定，但 Windows Server 本來就允許兩個，無法證明 RDP Wrapper 有作用（D3）。
- FR-014：「關機選項」是否包含重新啟動、睡眠與登入畫面沒有寫（D5）。
- FR-015：是否包含已套用到使用者的介面設定，與 US2-5 不一致（D2）。
- FR-016：只有 RDP Wrapper 寫了預設關閉，其他項目的預設沒有寫（R3）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 判斷 | 缺什麼 | 建議 |
|---|---|---|---|
| 001 | 有（US1-1、US1-3） | | |
| 002 | 有（US1-1、US1-4） | 定義問題見上 | D1 |
| 003 | 部分 | US1-1；沒有「第一次就帶入密碼」與「改掉後不再提醒」 | R1 |
| 004 | 部分 | US1-2；沒有「帶入密碼重跑」 | R1 |
| 005 | 有（US1-5） | 使用者檔案見上 | R2 |
| 006 | 有（US2-4、US2-5） | | |
| 007 | 有（US2-1） | | |
| 008 | 有（US2-1 到 US2-3） | | |
| 009 | 部分 | US3-1、US3-2、US3-5；伺服器版無法判定 | D3 |
| 010 | 部分 | 校驗碼不符只在 Edge | D4 |
| 011 | 有（US3-2、US3-3） | | |
| 012 | 無 | | D4 |
| 013 | 有（US3-4） | | |
| 014 | 有（US4-1、US4-2） | 定義問題見上 | D5 |
| 015 | 部分 | 找不到記錄沒有情境；規則見 006 | R4 |
| 016 | 部分 | US1-1、US3-1 只有整批套用，沒有整批還原與選單 | D6 |
| 017 | 無 | | D6 |

**Edge cases are identified**

- 沒有涵蓋：公開預設密碼不符合伺服器的密碼規則（R1）、還原會刪掉目前登入或最後一個管理帳號（R2）、
  防毒軟體攔截 RDP Wrapper（R5）、以 SYSTEM 身分註冊登入設定（D2）。

**Scope is clearly bounded**

- 整批套用時預設會做哪些事不明（R3）；支援的版本與版次依 006 的 R1。

**Dependencies and assumptions identified**

- 「沒有要留給 plan 的項目」不正確：相容設定檔的來源與版本、登入設定的實作與驗證方式都由 plan 決定（D7）。

### 成立的項目與判斷依據

- 無實作細節（兩項）：RDP Wrapper 是要安裝的對象本身。使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；必填章節完整；
  沒有 [NEEDS CLARIFICATION]，FR-012、FR-013 的「待確認」指舊專案沒有驗證依據。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都可計數，並有對應的 FR。
- 主要流程：帳號、登入設定、RDP Wrapper 與關機選項各有一個 User Story。

### 與 constitution 和其他規格的一致性

- **`bigred` 的提醒規則與 002 FR-007 不一致**：002 規定只要目前的密碼等於公開預設值，不論是否由呼叫端帶入都要提醒。本規格的 FR-003
  只涵蓋「沒有帶入」，與 US1「規則與 Ubuntu 相同」、SC-004「使用預設密碼的帳號 100% 提醒」也不一致（R1）。
- **原則 III**：公開預設密碼必須能真的建立帳號。Edge 規定不符合密碼規則就失敗；若預設值不符合伺服器的預設規則，不帶密碼的執行會永遠失敗。
  預設值與四個版本的實際規則都待確認（R1）。
- **還原規則**與 006 相同，有重複還原的問題（見 006 的 R2）。
- **原則 IX 與相容設定檔**：查證上游 `stascorp/rdpwrap` 最後一版是 2017 年的 v1.6.2，內附的設定檔停在 2018 年。社群維護的
  `sebaxakerhtc/rdpwrap.ini` 更新到 2026-11-16，有 20348、26100 與 19041 系列的項目；該 repo 沒有標示授權，所以不複製進本 repo，
  執行時以固定的 commit 下載。實際的 `termsrv.dll` 版本是否剛好有項目，待實測確認。
- 006 FR-010 與本規格 FR-010 的第三方執行檔都不放進 repo，符合原則 IV。

### 建議修改：會改變或新增規則（待維護者決定）

- **R1（FR-003、FR-004、Edge）** 改為：「密碼規則 MUST 與 002 的 FR-007、FR-008 相同：只要目前的密碼等於公開預設值，不論是否由呼叫端帶入，
  都 MUST 提醒；整批執行時提醒在整趟輸出的最後；密碼 MUST NOT 出現在輸出中，公開預設值除外。登入指本機、遠端桌面與 SSH 的互動登入。
  公開預設值 MUST 符合四個支援版本的預設密碼規則。」
  新增情境：「帶入非預設的密碼時不提醒」、「帶入等於預設值的密碼時仍提醒」、「改掉後不再提醒」、「帳號已存在且帶入密碼時更新密碼」。
- **R2（FR-005、US1-5）** 補上：「刪除帳號時 MUST 保留使用者的檔案並寫明位置。會刪掉目前登入的帳號或最後一個可用的管理帳號時，
  MUST 停止並回報失敗，不刪除。」
- **R3（FR-016）** 補上：「整批套用時，帳號、登入設定與隱藏關機選項預設開啟，RDP Wrapper 預設關閉。」這是舊專案的預設。
- **R4（FR-015）** 改為：「還原規則 MUST 與 006 的 FR-015、FR-016 相同。」內容依 006 的 R2。
- **R5（FR-009、Edge）** 補上：「安裝時 MUST 說明 RDP Wrapper 不是微軟支援的功能，使用者要自行確認授權。防毒軟體攔截時 MUST 停止並回報失敗，
  MUST NOT 自動關閉防毒或加入排除清單。」

### 建議修改：只補清楚定義或情境

- **D1（FR-001、FR-002）** 「呼叫端提供清單時只依清單建立，不另外建立 `bigred`。每個帳號可分別帶入密碼，沒有帶入的使用公開預設值並依 FR-003 提醒。」
- **D2（FR-006、FR-015、Edge）** 「還原登入設定只影響之後第一次登入的使用者，已套用的值不變。」「以系統身分可以註冊，只有套用會拒絕。」
- **D3（US3-2、Independent Test）** 「用戶端 Windows 以兩個帳號、Windows Server 以三個帳號同時連線。」
- **D4（US3 新增情境）** 「執行狀態檢查時，列出 RDP Wrapper 是否安裝、遠端桌面服務是否執行，以及設定檔是否支援目前的 Windows」；
  「校驗碼不符時停止，遠端桌面服務不變」。
- **D5（FR-014）** 「關機選項指開始功能表與安全性畫面的關機、重新啟動、睡眠與休眠；不包含登入畫面，也不限制指令。」
- **D6（US1、US4 新增情境）** 「從選單與整批還原都能執行本功能的項目」；「實機驗證以實際登入的使用者讀回登入設定，且四個版本都有結果」。
- **D7（Assumptions）** 「留給 plan 的項目：相容設定檔的來源與固定版本、判斷密碼是否仍為預設值的方式、遠端桌面登入的自動驗證方式。」

### 實機驗證可行性

映像、磁碟、授權與工具見 006 的同名章節。本功能另外需要遠端桌面用戶端，維護者的機器目前沒有 FreeRDP（Ubuntu 24.04 套件庫有）。
防毒是否攔截 RDP Wrapper、工作列縮圖設定在 Windows 11 是否有效，都要實測確認。

### 建議的 plan-input.md 項目

- [constraint] 密碼以環境變數帶入，不接受命令列參數，也不寫入清單、記錄檔或原值記錄
- [constraint] 判斷是否仍為預設密碼時，不可用反覆嘗試登入的方式，以免觸發帳號鎖定
- [constraint] 相容設定檔以固定的 commit 下載並比對校驗碼；不執行上游的批次檔或安裝視窗
- [constraint] 實測沿用 006 的 Windows VM 流程；維護工具只用 Python 標準函式庫
- [constraint] `.ps1` 一律使用 UTF-8 with BOM；附帶的內容內嵌在腳本
- [not-a-constraint] 舊專案建立的帳號不能自行更改密碼，與「提醒到改掉為止」衝突，不能沿用
- [not-a-constraint] 舊專案的登入設定每次登入都強制覆寫，與 FR-008 不符，不能沿用
- [not-a-constraint] 舊專案的 RDP Wrapper 安裝會等待視窗關閉，與 FR-009 不符，不能沿用
