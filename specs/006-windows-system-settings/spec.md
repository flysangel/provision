# Feature Specification: Windows 系統設定

**Feature Branch**: `006-windows-system-settings`

**Created**: 2026-12-29

**Status**: Draft

**Input**: User description: "Windows 系統設定的取用、整批套用與還原、各項設定，以及實機驗證；內容依 2026-12-29 維護者確認的決定摘要。"

## User Scenarios & Testing *(mandatory)*

支援的系統版本是 Windows Server 2022、Windows Server 2025、Windows 10 與 Windows 11。

### User Story 1 - 單獨套用一項設定 (Priority: P1)

`infra` 在 VM 首次開機時，或手動執行的人，只取得一項設定的腳本並套用，全程不需有人操作。

**Why this priority**: VM 首次開機就是這樣取用，也是整批套用的基本單位。

**Independent Test**: 在每個支援版本的乾淨 VM 上，逐項只取得該項腳本並套用兩次，需要時重開機，由腳本以外的管道讀回狀態。

**Acceptance Scenarios**:

1. **Given** 乾淨的 VM，**When** 只取得某一項設定的腳本並執行，**Then** 該設定生效，全程不需人操作。
2. **Given** 已套用某一項設定，**When** 再執行一次，**Then** 狀態不變。
3. **Given** 套用了需要重開機的設定（TLS 通訊協定與加密套件、pagefile），**When** 重開機，**Then** 讀回為已生效。
4. **Given** 不支援的 Windows 版本，**When** 執行，**Then** 在改動系統之前就拒絕。

---

### User Story 2 - 還原成套用前的狀態 (Priority: P1)

執行的人還原某一項設定，機器回到套用前的狀態，而不是一律變成 Windows 預設值。

**Why this priority**: 套用與還原成對，才能在既有機器上安心套用。

**Independent Test**: 先把機器改成非預設值，套用兩次後還原，比對還原後與套用前的值。

**Acceptance Scenarios**:

1. **Given** 某張網卡原本就停用 IPv6，**When** 套用停用 IPv6 後還原，**Then** 該網卡仍為停用，其他網卡恢復啟用。
2. **Given** 套用過兩次，**When** 還原，**Then** 設回第一次套用前的值。
3. **Given** 機器原本就裝有 7-Zip 或 OpenSSH，**When** 套用後還原，**Then** 不移除它們。
4. **Given** 找不到原值的記錄，**When** 還原，**Then** 使用 Windows 預設值並說明。

---

### User Story 3 - 整批套用、整批還原與勾選 (Priority: P2)

手動執行的人下載整包，依旗標一次套用或還原多項；也可以從線上選單勾選要套用的項目。

**Why this priority**: 方便設定整台機器，但每一項都已能單獨執行。

**Independent Test**: 關閉其中一項旗標並讓另一項必定失敗，執行整批套用與整批還原，核對結果清單。

**Acceptance Scenarios**:

1. **Given** 某項旗標為關閉，**When** 整批套用或整批還原，**Then** 該項不執行。
2. **Given** 其中一項會失敗，**When** 整批套用、整批還原或勾選多項執行，**Then** 其他項目仍會執行，
   結尾列出每項成功、略過或失敗與原因，整體回報失敗。
3. **Given** 有圖形介面的 Windows，**When** 開啟線上選單，**Then** 列出該版本可用的項目供勾選。
4. **Given** 沒有圖形介面的環境，**When** 開啟線上選單，**Then** 說明原因並指向整批方式，不執行任何項目。
5. **Given** 已有兩個發佈版，**When** 指定較舊的版本下載整包，**Then** 整包的全部腳本都來自較舊的版本，
   輸出寫明版本且標示為指定的。
6. **Given** 已有兩個發佈版，且預設分支上有尚未發佈的改動，**When** 不指定版本下載整包，**Then** 得到最新的已發佈版本，
   不含尚未發佈的改動，輸出寫明版本且標示為自動選的。
7. **Given** 指定的版本不存在，或沒有指定版本且無法得知最新的已發佈版本，**When** 下載整包，**Then** 停止並回報失敗，
   不改用其他版本或未發佈的內容。
8. **Given** 已有未修改過的舊複本，**When** 再次下載整包，**Then** 直接換成新的內容。
9. **Given** 舊複本中有檔案被修改或多出檔案，**When** 再次下載整包，**Then** 停止並列出是哪些檔案，原有內容不變。
10. **Given** 同上，**When** 明確指定要覆蓋，**Then** 換成新的內容。

---

### User Story 4 - 自動驗證 Windows 設定 (Priority: P2)

維護者在本機一次驗證各項設定在四個 Windows 版本上的套用、重跑與還原，結果可供發佈步驟核對。

**Why this priority**: 發佈前必須有通過紀錄；人工逐項確認四個版本容易遺漏。

**Independent Test**: 準備一項正確的設定與一項還原不完整的設定，執行自動驗證並核對判定。

**Acceptance Scenarios**:

1. **Given** 一項設定，**When** 執行自動驗證，**Then** 在每個支援版本的乾淨 VM 上依序套用、再套用一次、需要時重開機、還原，
   每步都由腳本以外的管道讀回實際狀態。
2. **Given** 還原後狀態與套用前不同，**When** 執行自動驗證，**Then** 判定為失敗。
3. **Given** 驗證完成，**When** 執行發佈步驟，**Then** 能核對到每項設定在每個版本的結果。

### Edge Cases

- 沒有系統管理員權限：在改動系統之前就停止並回報失敗。
- 整批套用時同時有 OpenSSH 與停用自動更新：先安裝 OpenSSH，因為它可能需要從 Windows Update 取得。
- 經由 SSH 還原 OpenSSH：連線會中斷，還原仍要完成。
- 上游下架 IIS Crypto 或校驗碼不符：停止並回報失敗，不更動 TLS 設定。
- 機器不支援休眠：該步驟標明「略過」。
- 下載整包時目前目錄已有舊複本：依 `specs/001-access-release-verify` 的 FR-007 處理。

## Requirements *(mandatory)*

### Functional Requirements

**取用與整批執行**

- **FR-001**: 每一項設定 MUST 能只取得單一腳本就執行，且全程 MUST NOT 需要人操作。
- **FR-002**: 系統 MUST 能依指定版本下載整包；版本規則與舊複本的處理 MUST 依 `specs/001-access-release-verify`。
- **FR-003**: 系統 MUST 能依旗標整批套用與整批還原，兩者 MUST 使用同一組旗標；本功能的各項設定預設開啟。
- **FR-004**: 系統 MUST 提供線上勾選選單；沒有圖形介面時 MUST 說明原因並結束。
- **FR-005**: 整批套用、整批還原與勾選多項時，一項失敗 MUST NOT 影響其他項目；結尾 MUST 列出每項成功、略過或失敗與原因，
  有任何失敗 MUST 整體回報失敗。
- **FR-006**: 整批套用時，停用自動更新 MUST 排在 OpenSSH 之後。

**設定項目（各有套用與還原）**

- **FR-007**: 系統 MUST 能安裝 7-Zip。
- **FR-008**: 系統 MUST 能停用最近新增的應用程式與最近使用的文件、隱藏 OneDrive 側邊欄、關閉休眠，
  並把 pagefile 固定為 128 到 512 MB（重開機後生效）。
- **FR-009**: 系統 MUST 能以最佳實務範本調整整機的 TLS 通訊協定與加密套件（重開機後生效）。
- **FR-010**: FR-009 所需的 IIS Crypto MUST 在執行時從上游下載固定版本並比對校驗碼，MUST NOT 放進 repo。
- **FR-011**: 系統 MUST 能停用網路介面的 IPv6。
- **FR-012**: 系統 MUST 能安裝 OpenSSH 的 Client 與 Server、讓服務自動啟動，並在所有網路設定檔開放 22 埠。
- **FR-013**: 系統 MUST 能啟用平衡電源計劃，並把顯示、睡眠與休眠逾時設為從不。
- **FR-014**: 系統 MUST 能移除 WSUS 伺服器設定並以政策停用自動更新。

**還原**

- **FR-015**: 第一次套用時 MUST 在該機器上記下原值；重複套用 MUST NOT 覆蓋已記下的原值。
- **FR-016**: 還原 MUST 設回套用前的值，包含 pagefile 與 WSUS 伺服器設定；找不到記錄時 MUST 使用 Windows 預設值並說明。
- **FR-017**: 還原 MUST NOT 移除套用前就存在的軟體與能力。

**驗證**

- **FR-018**: 系統 MUST 提供不需要 Windows 的離線結構檢查，確認旗標、選單與各項設定的腳本互相對應。（待確認）
- **FR-019**: 系統 MUST 在四個支援版本的乾淨 VM 上全自動驗證每項設定：套用、再套用一次、需要時重開機、還原；
  每步 MUST 由腳本以外的管道讀回實際狀態。
- **FR-020**: 驗證結果 MUST 能供 `specs/001-access-release-verify` 的發佈步驟核對。

**不包含**

- 以修改 `termsrv.dll` 開放多人同時遠端桌面的功能（`RDPMultiSession`）及其還原；旗標、選單與離線結構檢查 MUST NOT 列出它。
- 禁用網址形狀的檢查。
- 帳號、遠端桌面與登入時的使用者設定（屬於 Windows 帳號、遠端桌面與登入設定）。

### Key Entities

- **設定項目**: 一項可獨立套用與還原的 Windows 設定。
- **旗標**: 整批套用與整批還原時，決定某個設定項目是否執行。
- **原值記錄**: 某台機器第一次套用某個設定項目之前的狀態。

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 每項設定在四個支援版本上，套用後 100% 由腳本以外的管道讀回為已生效。
- **SC-002**: 每項設定套用兩次後還原，100% 的值與第一次套用前相同。
- **SC-003**: 單獨執行任何一項設定時，需要人操作的次數為 0。
- **SC-004**: 整批或勾選多項執行時，100% 的項目都有明確的結果（成功、略過或失敗）。
- **SC-005**: repo 中第三方執行檔的數量為 0。

## Assumptions

- 依賴 `specs/001-access-release-verify`（版本規則、舊複本處理、發佈步驟）；與 Linux 的功能互不依賴。
- FR-018 在舊專案沒有驗證依據，標為待確認，在這個 repo 驗證後才能當成事實。
- 舊專案只在 Windows Server 2025 實機驗證過；其他三個版本的行為待確認，由 FR-019 驗證。
- 執行時下載 IIS Crypto 需要連網；上游下架時該項會失敗。這是維護者接受的代價。
- 留給 plan 的決定：四個 Windows 版本實機驗證用的安裝映像從哪裡取得、怎麼準備 VM。
- 沒有延後決定的項目。
