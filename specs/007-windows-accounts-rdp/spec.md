# Feature Specification: Windows 帳號、遠端桌面與登入設定

**Feature Branch**: `007-windows-accounts-rdp`

**Created**: 2026-12-29

**Status**: Draft

**Input**: User description: "Windows 的本機帳號、關機選項、RDP Wrapper 與登入時的使用者設定；內容依 2026-12-29 維護者確認的決定摘要。"

## User Scenarios & Testing *(mandatory)*

支援的系統版本是 Windows Server 2022、Windows Server 2025、Windows 10 與 Windows 11。

### User Story 1 - 建立可遠端登入的帳號 (Priority: P1)

執行的人在 Windows 上建立帳號。預設建立 `bigred` 管理帳號，規則與 Ubuntu 相同；需要其他帳號時提供自己的清單。

**Why this priority**: 有帳號才能登入與管理機器，登入設定與遠端桌面也以它為前提。

**Independent Test**: 分別以帶入密碼、不帶密碼、自訂清單、改過密碼後重跑四種情況執行，以遠端桌面登入核對。

**Acceptance Scenarios**:

1. **Given** 沒有 `bigred` 的機器，**When** 不帶密碼整批套用，**Then** 建立 `bigred` 管理帳號並可遠端桌面登入，
   使用公開預設密碼，結尾與該帳號每次登入時提醒更改，直到改掉為止。
2. **Given** 使用者已改過密碼，**When** 不帶密碼重跑，**Then** 密碼不變。
3. **Given** 呼叫端提供自己的清單，**When** 執行，**Then** 依清單建立帳號並加入指定的群組，且可遠端桌面登入。
4. **Given** 沒有提供清單，**When** 執行，**Then** 只建立 `bigred`，不建立 `rbean` 與 `gbean`。
5. **Given** 有套用前就存在與由本專案建立的帳號，**When** 還原，**Then** 只刪除後者；前者保留，只把群組設回原本的狀態。

---

### User Story 2 - 登入時套用使用者設定 (Priority: P2)

每個使用者第一次登入時，自動得到一致的介面設定；之後自己改掉的內容會保留。

**Why this priority**: 改善使用體驗，不影響機器能否使用。

**Independent Test**: 以兩個帳號先後登入核對設定，其中一個改掉設定後再登入一次；再建立新帳號並登入。

**Acceptance Scenarios**:

1. **Given** 已註冊登入設定，**When** 使用者第一次登入，**Then** 檔案總管預設開啟「此電腦」並顯示副檔名，工作列縮圖預覽已停用。
2. **Given** 使用者已改掉其中一項，**When** 再次登入，**Then** 保留使用者的修改。
3. **Given** 註冊之後才建立的帳號，**When** 第一次登入，**Then** 同樣會套用。
4. **Given** 只指定其中一項，**When** 註冊，**Then** 只套用該項。
5. **Given** 已註冊登入設定，**When** 還原，**Then** 之後登入的新使用者不再套用。

---

### User Story 3 - 多人同時使用遠端桌面 (Priority: P3)

執行的人明確開啟 RDP Wrapper，讓不同使用者能同時以遠端桌面連線。

**Why this priority**: 只有部分機器需要，且預設關閉。

**Independent Test**: 在每個支援版本安裝後，以兩個不同帳號同時連線；再以不支援的 Windows 內部版本執行安裝。

**Acceptance Scenarios**:

1. **Given** 沒有明確開啟，**When** 整批套用，**Then** 不安裝 RDP Wrapper。
2. **Given** 固定的設定檔支援目前的 Windows，**When** 安裝，**Then** 全程不需人操作視窗，完成後兩個不同帳號可同時連線。
3. **Given** 固定的設定檔不支援目前的 Windows，**When** 安裝，**Then** 回報失敗並說明原因。
4. **Given** Windows 更新後不再相容，**When** 明確執行更新指令，**Then** 取得最新的設定檔，且不執行任何上游腳本。
5. **Given** 已安裝 RDP Wrapper，**When** 解除安裝，**Then** 遠端桌面服務回到套用前的狀態。

---

### User Story 4 - 隱藏關機選項 (Priority: P3)

執行的人隱藏所有工作階段的關機選項，避免遠端使用者誤關機器；需要時可以還原。

**Why this priority**: 單一且獨立的設定。

**Independent Test**: 套用後以遠端桌面登入檢查選單，還原後再檢查一次。

**Acceptance Scenarios**:

1. **Given** 已套用，**When** 任一使用者登入，**Then** 看不到關機選項。
2. **Given** 已套用，**When** 還原，**Then** 回到套用前的狀態。

### Edge Cases

- 密碼不符合該機器的密碼規則：停止並回報失敗，不留下不完整的帳號。
- 清單中的群組不存在或格式錯誤：在建立任何帳號之前就停止，並指出是哪一筆。
- 上游下架 RDP Wrapper 或校驗碼不符：停止並回報失敗，不更動遠端桌面服務。
- 更新後取得的設定檔仍不支援目前的 Windows：回報失敗並說明。
- 以系統身分執行登入設定：拒絕執行，因為設定必須寫入實際登入的使用者。
- 使用者在套用時已經登入：下一次登入時才套用。

## Requirements *(mandatory)*

### Functional Requirements

**帳號**

- **FR-001**: 系統 MUST 能依清單建立本機帳號，加入指定的群組，並允許以遠端桌面登入。
- **FR-002**: 整批套用 MUST 預設建立 `bigred` 管理帳號；其他帳號 MUST 由呼叫端提供自己的清單，MUST NOT 預設建立 `rbean` 與 `gbean`。
- **FR-003**: 密碼 MUST 可由呼叫端帶入；沒有帶入時使用公開預設值，並 MUST 在執行結尾與該帳號每次登入時提醒更改，直到改掉為止。
- **FR-004**: 帳號已存在時 MUST NOT 更動密碼，除非呼叫端這次明確帶入。
- **FR-005**: 還原 MUST 只刪除由本專案建立的帳號；套用前就存在的帳號 MUST 保留，只還原群組。

**登入時的使用者設定**

- **FR-006**: 系統 MUST 能註冊與移除登入時套用的使用者設定，並可指定只註冊其中幾項。
- **FR-007**: 使用者設定 MUST 包含：檔案總管預設開啟「此電腦」並顯示副檔名、停用工作列縮圖預覽。
- **FR-008**: 使用者設定 MUST 對每個使用者只在第一次登入時套用一次，之後 MUST 保留使用者的修改；
  註冊之後才建立的帳號 MUST 也會套用。

**RDP Wrapper**

- **FR-009**: 系統 MUST 能安裝與解除安裝 RDP Wrapper，全程 MUST NOT 需要人操作視窗；整批套用時 MUST 預設關閉。
- **FR-010**: RDP Wrapper 的執行檔 MUST 在執行時從上游下載固定版本並比對校驗碼，MUST NOT 放進 repo。
- **FR-011**: 安裝時 MUST 使用固定版本且比對過校驗碼的相容設定檔；不支援目前的 Windows 時 MUST 回報失敗。
- **FR-012**: 系統 MUST 能檢查 RDP Wrapper 與遠端桌面服務的狀態，以及設定檔是否支援目前的 Windows。（待確認）
- **FR-013**: 系統 MUST 提供需明確執行的更新指令取得最新的相容設定檔，並列入例外清單；MUST 只下載設定資料，
  MUST NOT 執行上游腳本。（待確認）

**關機選項**

- **FR-014**: 系統 MUST 能隱藏所有工作階段的關機選項。

**還原與驗證**

- **FR-015**: 還原 MUST 設回第一次套用前的值；找不到記錄時 MUST 使用 Windows 預設值並說明。
- **FR-016**: 本功能的項目 MUST 能用 `specs/006-windows-system-settings` 的整批套用、整批還原與勾選選單執行。
- **FR-017**: 實機驗證 MUST 依 `specs/006-windows-system-settings` 的方式，在四個支援版本上全自動執行；
  登入時的使用者設定 MUST 以實際登入的使用者確認。

**不包含**

- 以修改 `termsrv.dll` 開放多人同時遠端桌面的功能（`RDPMultiSession`）及其還原。

### Key Entities

- **帳號清單**: 要建立的帳號與所屬群組；不包含密碼。
- **登入設定**: 對每個使用者套用一次的介面設定。
- **相容設定檔**: RDP Wrapper 用來支援特定 Windows 內部版本的資料。

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 在四個支援版本上，建立的帳號 100% 能以遠端桌面登入。
- **SC-002**: 使用者改過的密碼與介面設定，在重跑與再次登入後被更動的次數為 0（明確帶入密碼除外）。
- **SC-003**: 還原後，套用前就存在的帳號被刪除的數量為 0，由本專案建立的帳號殘留數量為 0。
- **SC-004**: 使用預設密碼的帳號，改掉密碼之前 100% 的登入都出現提醒，改掉之後 0 次出現。
- **SC-005**: 安裝 RDP Wrapper 時需要人操作的次數為 0；不相容的 Windows 100% 回報失敗。

## Assumptions

- 依賴 `specs/001-access-release-verify`（取用與發佈）與 `specs/006-windows-system-settings`（整批執行、選單、還原記錄、實機驗證）。
- FR-012 與 FR-013 在舊專案沒有驗證依據，標為待確認，在這個 repo 驗證後才能當成事實。
- 舊專案只在 Windows Server 2025 實機驗證過；RDP Wrapper 與登入設定在其他三個版本的行為待確認。
- 已知風險：改掉預設密碼之前，連得到機器的人都能以 `bigred` 登入並管理機器。這是維護者接受的決定。
- 執行時下載 RDP Wrapper 需要連網；上游下架時會失敗。這是維護者接受的代價。
- 沒有延後決定的項目，也沒有專屬於這個功能、要留給 plan 的項目。
