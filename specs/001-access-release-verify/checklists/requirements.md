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
- [ ] Requirements are testable and unambiguous
- [x] Success criteria are measurable
- [x] Success criteria are technology-agnostic (no implementation details)
- [ ] All acceptance scenarios are defined
- [x] Edge cases are identified
- [ ] Scope is clearly bounded
- [x] Dependencies and assumptions identified

## Feature Readiness

- [ ] All functional requirements have clear acceptance criteria
- [x] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-29 逐項對照 `spec.md` 審查：12 項成立，4 項不成立。先前的勾選是腳本一次打勾，不是審查結果，以這次為準。
US2-3 表示 User Story 2 的第 3 個驗收情境；S1 到 S12 是文末的建議修改。

### 不成立的項目

**Requirements are testable and unambiguous**

- FR-010：「腳本的共同規矩」沒有列出離線檢查要查哪幾條（S2）。
- FR-012：沒有說明自我檢查要確認什麼，也沒有定義「離線」（S1）。
- FR-014：「`images` 建置映像時會用到的腳本」在這個 repo 內沒有判斷依據（S3）。
- FR-018：沒有定義何時算「略過」，例如缺少實測工具時是略過還是失敗（S4）。
- FR-023：沒有說明版本號與「不相容」由誰判定（S9）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

- 完全沒有驗收情境：FR-005（S11）、FR-012（S1）、FR-023（S9）。
- 只有部分情境：
  - FR-006：US4-1 只涵蓋 Ubuntu，沒有 Alpine（S12）。
  - FR-007：US4-2 到 US4-4 沒有涵蓋「Linux 與 Windows 一致」（S11）。
  - FR-010：US2-1 只涵蓋缺少驗證腳本與宣告，沒有語法、格式與其他規矩（S2）。
  - FR-013：US2-3 只涵蓋容器與 VM，沒有系統容器（S5）。
  - FR-014：沒有「映像用的腳本必須包含容器」的情境（S3）。
  - FR-018：US3-4 只涵蓋發佈時如何看待略過，沒有實測時如何判定（S4）。
  - FR-022：US3-5 只有檢查全過的情況，沒有因未通過而拒絕發佈的情況（S8）。
- 只在 Edge Cases 寫了結果，沒有 Given/When/Then 情境：FR-017 的逾時與覆寫（S6）、FR-019（S7）、FR-025（S10）。
- 反向缺口：Edge Cases 要求拒絕不支援的系統版本，但沒有對應的 FR，FR-025 只涵蓋處理器架構（S10）。
- 其餘 FR（001 到 004、008、009、011、015、016、020、021、024）都有對應情境。

**Scope is clearly bounded**

- FR-005 與 FR-007 要求 Windows 也遵守，但「不包含」把 Windows 的取用入口劃給 006，看不出 001 完成時
  要不要交付與驗收 Windows 的部分（S11）。

### 成立的項目與判斷依據

- 無實作細節（兩項）：GitHub 是 constitution 原則 IV 的既定條件；git hook、gitleaks 與 Taskfile 只出現在「不包含」。
- 使用者價值：每個 User Story 都說明誰需要它與優先順序的理由。
- 非技術讀者：以 spec 定義的三種使用者（維護者、下游、手動執行的人）能讀懂為準；對完全沒有技術背景的人並不成立。
- 必填章節完整；沒有 [NEEDS CLARIFICATION]。FR-006、FR-008、FR-019 的「待確認」指舊專案沒有驗證依據，不是需求未定。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-006 都是可計數的結果，並各有對應的 FR。
- Edge Cases：涵蓋版本不存在、無法連網、下載中斷、第一次發佈、逾時與中止。
- 依賴與假設：列出待確認項目、留給 plan 的決定、本機所需能力與前後依賴。
- 主要流程：取用、驗證、發佈、整組下載與查詢各有一個 User Story。

### 建議的規格修改（待維護者決定，尚未寫入 `spec.md`）

- **S1（FR-012）** 改為：「系統 MUST 提供驗證工具自身的自我檢查，以已知結果的示範案例確認工具能正確判定通過、略過與失敗；
  執行時 MUST NOT 需要網路、容器或 VM。」
  新增情境：「**Given** 驗證工具會把某個應失敗的示範案例判為通過，**When** 執行自我檢查，**Then** 檢查失敗並指出是哪個案例。」
- **S2（FR-010）** 改為：「離線檢查 MUST 涵蓋語法、格式，以及每支腳本都有驗證腳本、宣告支援的實測環境、設定為任一步失敗就停止；
  可重複執行與讀回實際狀態由實測確認。」
  新增情境：「**Given** 一支有語法錯誤、格式不符或沒有設定失敗即停止的腳本，**When** 執行離線檢查，**Then** 檢查失敗並指出是哪一支與原因。」
- **S3（FR-014）** 後半改為：「標示為供映像建置使用的腳本，宣告的環境 MUST 包含容器。」
  新增情境：「**Given** 一支標示為供映像建置使用、但沒有宣告容器的腳本，**When** 執行離線檢查，**Then** 檢查失敗並指出是哪一支。」
- **S4（FR-018）** 補上：「腳本沒有宣告支援該環境時 MUST 為略過並寫明原因；有宣告卻無法執行（包含缺少實測工具）MUST 為失敗。」
  新增情境：「**Given** 一支只宣告支援 VM 的腳本，**When** 執行容器實測，**Then** 結果為略過並寫明原因。」
  「**Given** 本機缺少某一層的實測工具，**When** 對宣告支援該層的腳本執行實測，**Then** 結果為失敗。」
- **S5（FR-013）** US2-3 改為宣告支援容器、系統容器與 VM 的腳本，並在三種環境各執行兩次；US2-5 改為「執行任一層實測」。
- **S6（FR-017）** 新增情境：「**Given** 維護者把時限設得比腳本執行時間短，**When** 執行 VM 實測，**Then** 逾時後判定為失敗。」
- **S7（FR-019）** 新增情境：「**Given** 自我檢查會失敗，**When** 執行組合驗證，**Then** 離線檢查先執行，自我檢查失敗後中止，三層實測都不執行。」
- **S8（FR-022）** 新增情境：「**Given** 實測紀錄齊全但離線檢查未全部通過，**When** 執行發佈步驟，**Then** 拒絕發佈並列出未通過的項目。」
- **S9（FR-023）** 補上：「版本號與是否不相容由維護者在發佈時指定；版本號不大於上一版，或標示不相容卻沒有升主版號（0.x 期間除外）時，
  發佈步驟 MUST 拒絕。」
  新增情境：「**Given** 上一版是 1.2.0 且這次標示為不相容，**When** 以 1.3.0 發佈，**Then** 拒絕發佈並說明要升主版號。」
- **S10（FR-025）** 改為：「系統只支援 x86-64 與列入支援的系統版本；其他架構或系統版本 MUST 在改動系統之前拒絕執行。」
  新增情境：「**Given** 一台 Ubuntu 20.04 或非 x86-64 的機器，**When** 執行任一腳本，**Then** 在改動系統之前拒絕並說明原因。」
- **S11（FR-005、FR-007）** 各補一句：「本功能交付規則與 Linux 的實作；Windows 的實作與驗收屬於 `specs/006-windows-system-settings`。」
  006 的 FR-002 也沒有驗收情境，建議一併補上。
- **S12（FR-006）** US4-1 改為「下載 Alpine 或 Ubuntu 整組並指定版本」。
