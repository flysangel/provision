# Specification Quality Checklist: Linux 系統設定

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

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0 與 001 的約定審查兩次。第一次有 7 項不成立；維護者採用全部建議
（R1 到 R12、D1 到 D16，R3 另補「案例定義改變時舊紀錄失效」）並寫入規格後，第二次審查有 15 項成立，1 項不成立。
US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases。

### 不成立的項目

**Requirements are testable and unambiguous**

- US4-5 與 FR-017 在一種情況下互相衝突：US4-5 要求在沒有執行過一鍵基準的主機上，單獨執行任一項設定都會生效；FR-017 要求
  主機沒有其他可使用 sudo 的帳號時停止，不鎖定 root。在只有 root 的主機上單獨執行鎖定 root，兩者不可能同時成立。
  - 建議：保留 FR-017，把 US4-5 的前提改為「沒有執行過一鍵基準，且已有可使用 sudo 的帳號的主機」。
  - 另一個選項：讓鎖定 root 的腳本先自動建立 `bigred`；代價是只想鎖定 root 的人會多出一個使用公開預設密碼的帳號。

其餘原因都已解決：環境的分類（FR-025）、常用工具（FR-005）、UID（FR-006）、提醒的條件（FR-007）、swap 大小（FR-010）、
校時的判定（FR-012）、管理群組（FR-017）、等待時限（FR-019）與各項預設值（FR-020、FR-022、FR-023）。

### 第一次不成立、修改後成立的項目

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 對應情境 | FR | 對應情境 |
|---|---|---|---|
| 001 | US1-1、US1-3、US1-4 | 015 | US3-1、US3-2 |
| 002 | US1-2 | 016 | US3-3、US3-4 |
| 003 | US1-1（完成後 swap 為停用） | 017 | US1-1、Edge |
| 004 | US4-5 | 018 | US1-2、US4-10 |
| 005 | US1-5 | 019 | US1-2、US4-11、Edge |
| 006 | US1-1、US2-1、Edge | 020 | US1-2、US4-12 |
| 007 | US2-1、US2-2、US2-5 | 021 | US4-13、US4-14 |
| 008 | US2-3、US2-4 | 022 | US4-8 |
| 009 | US4-2、Edge | 023 | US4-3 |
| 010 | US4-1、Edge | 024 | US4-4、US4-9 |
| 011 | US1-1、US4-6 | 025 | US1-1、US3-3、US4-15、US5-5 |
| 012 | US1-1、US1-3、US4-3 | 026 | US5-1 |
| 013 | US1-1、US4-7 | 027 | US3-4、US5-2 到 US5-4 |
| 014 | US3-5 | | |

- FR-022 的「由需要它的腳本自己從 edge 取得」由 003 到 005 驗收。
- FR-025 的實體機沒有對應的實測環境，只能確認 VM、系統容器與一般容器的行為。

**User scenarios cover primary flows**：US4-15 涵蓋 `images` 建置映像，US5 涵蓋維護者驗證系統設定。

**Edge cases are identified**：補上 UID 不同、已有 swap、等待逾時與沒有其他管理帳號。

**Scope is clearly bounded**：FR-024 寫明 DNS 只適用於 Alpine，屬於基礎系統初始化。

**Dependencies and assumptions identified**：寫明實測方式由 FR-027 擴充，並列出留給 plan 的項目。

### 原本成立的 9 項與判斷依據（修改後仍成立）

- 無實作細節（兩項）：netplan、cloud-init、swap 等名稱是要設定的對象本身；FR-027 只描述實測要能做到什麼。
- 使用者價值；非技術讀者（以維護者、下游與手動執行的人能讀懂為準）；必填章節完整；沒有 [NEEDS CLARIFICATION]。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都是可計數的結果，並各有對應的 FR。

### 超出建議文字的內容

- FR-016 加上「該步驟本身不受此限」：否則容器第一次啟動時呼叫的產生步驟也會被禁止留下金鑰，與 US3-4 矛盾。
- US3-1 的「一台真正的機器」改為「有服務管理程式在執行的主機」，與 FR-015 用語一致。
- 新增 User Story 5。US5-1 是 R2 的建議情境；US5-2 到 US5-5 是為 FR-025、FR-027 與補充規則補的驗收情境，沒有新增規則。
- Assumptions 的 001 依賴加上「實測方式由 FR-027 擴充」。

### 與 constitution 和其他規格的一致性

- constitution、001 與 003 到 006：沒有發現矛盾。
- 001 的紀錄：內容指紋包含 `run.sh` 與 `lib/common.sh`，所以實作 002 時只要改到其中一個檔案，001 的 24 筆紀錄仍會失效，
  需要重新實測。FR-027 只保證新增案例定義這件事不會讓它們失效。
- 007：US1 寫「規則與 Ubuntu 相同」，但它的 FR-003 沒有說明呼叫端帶入的密碼等於預設值時是否提醒。審查 007 時需要確認。
