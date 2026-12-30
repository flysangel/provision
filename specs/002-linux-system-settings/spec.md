# Feature Specification: Linux 系統設定

**Feature Branch**: `002-linux-system-settings`

**Created**: 2026-12-29

**Status**: Draft

**Input**: User description: "Alpine 與 Ubuntu 的系統設定腳本，以及把主機一次拉到可用基準的一鍵設定；內容依 2026-12-29 維護者確認的決定摘要。"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - 一次把主機設定到可用基準 (Priority: P1)

`infra` 在 VM 首次開機時，或手動執行的人在剛裝好的主機上，執行一次一鍵基準設定，就得到兩個發行版一致的可用狀態。

**Why this priority**: 這是 VM 首次開機預設執行的內容，也是後面安裝腳本的基礎。

**Independent Test**: 在每個支援版本的全新 VM 上執行一鍵基準設定兩次並重開機，逐項讀回實際狀態。

**Acceptance Scenarios**:

1. **Given** 全新的 Alpine 或 Ubuntu VM，**When** 執行一鍵基準設定，**Then** 已完成基礎系統初始化、建立 `bigred`、停用 swap、開啟 IPv4 轉送、
   停用 IPv6、設好時區與校時、啟用開機腳本服務、設好 SSH、鎖定 root 密碼，且管理群組可免密碼使用 sudo。
2. **Given** 全新的 Ubuntu VM，**When** 執行一鍵基準設定，**Then** 另外設好 apt 來源、移除 cloud-init、設好語系與鍵盤，
   並在最後一步套用 netplan。
3. **Given** 已完成基準設定的主機，**When** 重開機，**Then** 上述設定仍然有效。
4. **Given** 已完成基準設定的主機，**When** 再執行一次，**Then** 狀態不變。
5. **Given** 完成基礎系統初始化的 VM，**When** 重開機並登入，**Then** 顯示登入訊息、常用工具都可執行、guest agent 執行中，
   tty1 顯示 MKS 儀表板；放入自訂的顯示內容後，儀表板會顯示它。

---

### User Story 2 - 建立可管理主機的使用者 (Priority: P1)

執行的人建立固定的 `bigred` 使用者。可以帶入自己的密碼；沒帶就用公開的預設值，並持續收到提醒直到改掉。

**Why this priority**: 帳號與密碼關係到主機能否登入與是否安全。

**Independent Test**: 分別在帶入密碼、不帶密碼、改過密碼後重跑三種情況下執行，核對能否登入與是否出現提醒。

**Acceptance Scenarios**:

1. **Given** 沒有 `bigred` 的主機，**When** 不帶密碼執行，**Then** 建立 UID 為 1001 的帳號並使用公開預設密碼，
   結尾提醒更改；之後該帳號每次登入都提醒。
2. **Given** 仍在使用預設密碼，**When** 使用者改掉密碼後再登入，**Then** 不再提醒。
3. **Given** 使用者已改過密碼，**When** 不帶密碼重跑，**Then** 密碼不變。
4. **Given** 帳號已存在，**When** 帶入密碼重跑，**Then** 密碼更新為帶入的值。
5. **Given** 沒有 `bigred` 的主機，**When** 帶入非預設的密碼執行，**Then** 能以該密碼登入，且結尾與登入時都不提醒。

---

### User Story 3 - 設定 SSH (Priority: P2)

執行的人設定 SSH，讓主機之間能免密碼互連；建置映像時不把任何私鑰包進映像。

**Why this priority**: 節點之間需要免密碼互連，同時不能讓公開映像散布私鑰。

**Independent Test**: 在 VM 上執行後以產生的金鑰登入自己；在映像建置中執行後檢查映像沒有任何私鑰，再啟動兩個容器比對金鑰。

**Acceptance Scenarios**:

1. **Given** 有服務管理程式在執行的主機，**When** 執行 SSH 設定，**Then** `/home` 的每個使用者都有無密碼金鑰並能用它登入自己，主機金鑰也已產生。
2. **Given** 使用者已有金鑰，**When** 執行 SSH 設定，**Then** 既有金鑰不被覆寫。
3. **Given** 正在建置映像，**When** 執行 SSH 設定或基礎系統初始化，**Then** 不產生使用者金鑰與主機金鑰，並標明「略過」。
4. **Given** 由同一個映像啟動的兩個容器，**When** 各自第一次啟動並呼叫金鑰產生步驟，**Then** 兩者的金鑰不同。
5. **Given** 已執行 SSH 設定的主機，**When** 讀回 SSH 的實際設定並嘗試連線，**Then** 客戶端不詢問主機金鑰、root 無法登入、
   使用者環境檔生效，且可使用 ssh-rsa。

---

### User Story 4 - 單獨執行某一項設定 (Priority: P2)

手動執行的人或其他腳本只執行其中一項設定，例如啟用 swap 或設定時區，並可改掉台灣的預設值；
`images` 建置映像時也逐支取用。

**Why this priority**: 後面的安裝腳本會串接個別設定，不一定需要整套基準。

**Independent Test**: 在全新 VM 上逐項單獨執行每支腳本並讀回狀態；再以覆寫的時區、校時伺服器、鏡射站與 DNS 執行一次。

**Acceptance Scenarios**:

1. **Given** 記憶體為 N GB 的主機，**When** 啟用 swap，**Then** swap 大小為 N 加 2 GB，重開機後仍有效。
2. **Given** 有啟用 swap 的主機，**When** 停用 swap，**Then** 立即停用、重開機後仍停用，只刪除實際當作 swap 使用的檔案。
3. **Given** 不指定任何值，**When** 設定時區、校時、套件來源與 DNS，**Then** 使用台灣預設值。
4. **Given** 指定了其他的值，**When** 執行同樣的設定，**Then** 使用指定的值。
5. **Given** 沒有執行過一鍵基準的主機（鎖定 root 時，主機另已有可使用 sudo 的帳號），**When** 只執行任一項設定，
   **Then** 該項設定生效，不需先手動執行其他腳本。
6. **Given** 全新的 VM，**When** 執行網路設定並重開機，**Then** IPv4 轉送為開啟、ICMP redirect 為關閉、IPv6 為停用。
7. **Given** 已啟用開機腳本服務並放入一支開機腳本，**When** 重開機，**Then** 該腳本已執行。
8. **Given** 不指定任何值，**When** 設定套件來源，**Then** Alpine 只啟用目前穩定版的 main 與 community，Ubuntu 沒有啟用 proposed。
9. **Given** 指定採用 DHCP 的 DNS，**When** 設定 DNS 並重開機，**Then** 使用 DHCP 給的值。
10. **Given** 已設定 apt 來源的 Ubuntu，**When** 讀回設定，**Then** 自動更新為停用。
11. **Given** cloud-init 或套件管理仍在進行，**When** 移除 cloud-init，**Then** 等它結束才移除；重開機後網路仍可連線。
12. **Given** 已設定語系的 Ubuntu，**When** 分別從本機 console 與 SSH 登入，**Then** 前者使用 en_US，後者使用 zh_TW。
13. **Given** 使用 DHCP 的 netplan 設定，**When** 套用，**Then** 改以網卡位址識別並附上靜態 IP 範本。
14. **Given** 沒有需要改動的內容，**When** 再執行一次 netplan 設定，**Then** 不套用 netplan，並標明「略過」。
15. **Given** 正在建置映像，**When** 依序執行基礎系統、`bigred`、校時、語系（只有 Ubuntu）、SSH 與 sudo 設定，
    **Then** 軟體與設定檔都已就位，只有完整系統才有的步驟標明「略過」，整體回報成功。

---

### User Story 5 - 驗證系統設定 (Priority: P2)

維護者為一支腳本定義多個實測案例，涵蓋重開機、帶入的值與登入檢查，發佈步驟會核對每個案例都通過。

**Why this priority**: 重開機後是否仍有效、登入時是否提醒等行為，執行兩次再讀回的實測無法確認。

**Independent Test**: 以示範腳本定義一個會通過與一個會失敗的案例，執行實測與發佈核對；再修改案例定義後重新核對。

**Acceptance Scenarios**:

1. **Given** 一支在容器內會略過啟動服務的腳本，**When** 執行容器實測，**Then** 驗證腳本確認軟體與設定檔已就位、服務沒有啟動，
   結果為通過；同一支腳本在 VM 實測中確認服務已啟動。
2. **Given** 一支定義了多個案例的腳本，案例包含前置狀態、帶入的值、重開機後再驗證與以指定使用者登入，**When** 執行實測，
   **Then** 每個案例都依定義執行；任一案例失敗時，該環境與系統版本判定為失敗。
3. **Given** 一支已有通過紀錄的腳本，**When** 修改它的案例定義，**Then** 舊的通過紀錄失效，發佈步驟視為缺少紀錄。
4. **Given** 一支沒有定義案例且已有通過紀錄的腳本，**When** 其他腳本新增案例，**Then** 它的通過紀錄仍然有效。
5. **Given** 系統容器，**When** 執行基礎系統初始化與 SSH 設定，**Then** SSH 服務執行中且金鑰已產生；
   guest agent 與 MKS 儀表板標明「略過」且沒有留下改動。

### Edge Cases

- 建立 `bigred` 時固定的 UID 已被別的使用者占用：停止並回報失敗，不更動該使用者。
- `bigred` 已存在但 UID 不同：保留原本的 UID 並說明。
- Ubuntu 套用 netplan：可能短暫中斷連線，所以在一鍵基準中排在最後一步；沒有需要改動的內容時不套用。
- 執行時 cloud-init 或套件管理仍在進行：等它結束再移除 cloud-init。
- cloud-init 或套件管理超過等待時限仍未結束：停止並回報失敗，不移除 cloud-init。
- 在容器內執行：只有完整系統才有的步驟（例如停用 swap、啟動服務）標明「略過」。
- 磁碟空間不足以建立 swap：停止並回報失敗，不留下不完整的 swap 檔。
- 啟用 swap 時已有啟用中的 swap：標明「略過」，不改變大小。
- 名稱像 swap 但不是 swap 的檔案：不刪除。
- 鎖定 root 時主機沒有其他可使用 sudo 的帳號：停止並回報失敗，不鎖定 root。

## Requirements *(mandatory)*

### Functional Requirements

**一鍵基準設定**

- **FR-001**: 系統 MUST 為 Alpine 與 Ubuntu 各提供一鍵基準設定，兩者都包含：基礎系統初始化、建立 `bigred`、停用 swap、
  IPv4 轉送與停用 IPv6、時區與校時、開機腳本服務、SSH 設定、鎖定 root 密碼與免密碼 sudo。
- **FR-002**: Ubuntu 的一鍵基準設定 MUST 另外包含 apt 來源、移除 cloud-init、語系與鍵盤，並 MUST 在最後一步套用 netplan。
- **FR-003**: 一鍵基準設定 MUST NOT 包含啟用 swap。
- **FR-004**: 每一項設定 MUST 也能單獨執行。

**兩個發行版都有的設定**

- **FR-005**: 基礎系統初始化 MUST 設定登入訊息並安裝常用工具；在 VM 上 MUST 另外安裝 guest agent，
  並在 tty1 啟動顯示主機與網路狀態的 MKS 儀表板，保留可擴充顯示內容的方式。常用工具的清單由 plan 列出，驗證時逐項確認。
- **FR-006**: 系統 MUST 能建立 UID 為 1001、可使用 sudo 的 `bigred` 使用者；`bigred` 已存在但 UID 不同時，MUST 保留原本的 UID 並說明。
- **FR-007**: `bigred` 的密碼 MUST 可由呼叫端帶入；沒有帶入時使用公開預設值，並 MUST 在執行結尾與該帳號每次登入時提醒更改，
  直到改掉為止。
  - 只要目前的密碼等於公開預設值，不論是否由呼叫端帶入，都 MUST 提醒；登入指本機 console 與 SSH 的互動登入。
  - 由一鍵基準設定串接時，提醒 MUST 出現在整趟輸出的最後。
  - 密碼 MUST NOT 出現在輸出中；公開預設值除外。
- **FR-008**: `bigred` 已存在時 MUST NOT 更動密碼，除非呼叫端這次明確帶入。
- **FR-009**: 停用 swap MUST 立即生效且重開機後仍有效，並 MUST 只刪除實際當作 swap 使用的檔案。
- **FR-010**: 啟用 swap MUST 建立大小為記憶體 GB 數加 2 的 swap，且重開機後仍有效。記憶體 GB 數四捨五入到整數；
  已有啟用中的 swap 時 MUST 標明「略過」，不改變大小。
- **FR-011**: 網路設定 MUST 開啟 IPv4 轉送、關閉 ICMP redirect 並停用 IPv6。
- **FR-012**: 系統 MUST 能設定時區並持續校時：校時服務 MUST 執行中、開機自動啟動，並使用設定的校時伺服器。
- **FR-013**: 系統 MUST 能啟用開機腳本服務，讓使用者放入的開機腳本在開機時執行。
- **FR-014**: SSH 設定 MUST 讓客戶端不詢問主機金鑰、禁止 root 登入、允許使用者環境檔，並放行 ssh-rsa。
- **FR-015**: 在有服務管理程式在執行的環境，SSH 設定 MUST 為 `/home` 的每個使用者產生無密碼金鑰並自我授權，也 MUST 產生主機金鑰；
  已有金鑰時 MUST NOT 覆寫。
- **FR-016**: 沒有服務管理程式在執行時，本功能的任何腳本結束後 MUST NOT 留下這次產生的使用者金鑰或主機金鑰，
  包含安裝套件時自動產生的；系統 MUST 提供可在容器第一次啟動時呼叫的產生步驟，該步驟本身不受此限。
- **FR-017**: 系統 MUST 能鎖定 root 密碼，並讓管理群組（Alpine 為 wheel，Ubuntu 為 sudo）免密碼使用 sudo。
  主機沒有其他可使用 sudo 的帳號時，MUST 停止並回報失敗，不鎖定 root。

**只有 Ubuntu 的設定**

- **FR-018**: 系統 MUST 能設定 apt 來源並停用自動更新。
- **FR-019**: 系統 MUST 能在 cloud-init 與套件管理結束後移除 cloud-init 及其設定與狀態。等待 MUST 有時限，
  超過時 MUST 停止並回報失敗，不移除 cloud-init。
- **FR-020**: 系統 MUST 能產生 en_US 與 zh_TW 語系並設定 US 鍵盤；登入時本機 console 使用英文，SSH 使用中文。
- **FR-021**: 系統 MUST 能讓使用 DHCP 的 netplan 設定改以網卡位址識別，並附上靜態 IP 範本；有改動時才套用。

**套件來源與預設值**

- **FR-022**: 預設 MUST 只啟用穩定來源：Alpine 為穩定版的 main 與 community，Ubuntu 不啟用 proposed。
  Ubuntu 啟用 main、restricted、universe、multiverse 的正式版、updates、security 與 backports。
  穩定版沒有的軟體由需要它的腳本自己從 edge 取得，MUST NOT 影響整台主機的套件來源。
- **FR-023**: 預設值 MUST 為：時區 Asia/Taipei、國家時間標準伺服器 `tock.stdtime.gov.tw`、
  Ubuntu 使用 Ubuntu 的台灣鏡射站 `http://tw.archive.ubuntu.com/ubuntu/`、
  Alpine 的 DNS 為 168.95.1.1 與 8.8.8.8。
- **FR-024**: 呼叫端 MUST 能覆寫時區、校時伺服器、鏡射站與 DNS；DNS MUST 也可改為採用 DHCP 給的值。
  DNS 設定只適用於 Alpine，屬於基礎系統初始化；Ubuntu 沿用 DHCP 或 netplan 的設定。
  沒有服務管理程式在執行時，DNS 設定 MUST 標明「略過」，因為它由容器引擎管理。

**執行環境與實測**

- **FR-025**: 系統 MUST 依執行環境決定要做的步驟，不做的步驟 MUST 標明「略過」與原因：
  1. 沒有服務管理程式在執行（建置映像時與一般容器）：照樣安裝軟體與寫入設定檔；啟動服務、swap、立即套用核心參數、
     移除 cloud-init、套用 netplan、guest agent 與 MKS 儀表板都略過；不產生 SSH 金鑰。
  2. 系統容器：服務與 SSH 金鑰照做；swap、套用 netplan、guest agent 與 MKS 儀表板略過。
  3. VM：全部都做。
  4. 實體機：除了 guest agent 與 MKS 儀表板，全部都做。
- **FR-026**: 步驟標明「略過」MUST NOT 改變實測結果的種類：該環境應做的部分都正確，且被略過的步驟沒有留下改動，才算通過。
  在某個環境中全部步驟都會略過的腳本 MUST NOT 宣告該環境，實測結果為略過；它被其他腳本串接時，由串接它的腳本的驗證涵蓋。
  有任何步驟只在 VM 才做的腳本 MUST 宣告 VM。
- **FR-027**: 實測 MUST 能為一支腳本定義多個案例，每個案例可指定前置狀態、帶入的值、重開機後再驗證，
  以及以指定使用者登入檢查；也 MUST 能比較同一映像啟動的兩個容器。
  - 每個案例都通過，該環境與系統版本才算通過，並由 `specs/001-access-release-verify` 的發佈步驟核對。
  - 案例的定義改變時，舊的通過紀錄 MUST 失效。
  - 沒有定義案例的腳本，判定方式與內容指紋 MUST 與 `specs/001-access-release-verify` 相同。

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 在每個支援版本的全新 VM 上，執行一次一鍵基準設定並重開機後，FR-001 與 FR-002 列出的項目 100% 讀回為已生效。
- **SC-002**: 每支腳本連續執行兩次，第二次之後的實際狀態與第一次相同。
- **SC-003**: 使用預設密碼的帳號，改掉密碼之前 100% 的登入都出現提醒，改掉之後 0 次出現。
- **SC-004**: 使用者改過的密碼，在不帶密碼重跑後 100% 保持不變。
- **SC-005**: 以這些腳本建置的映像中，私鑰數量為 0；同一映像啟動的任兩個容器金鑰都不同。

## Assumptions

- 依賴 `specs/001-access-release-verify`：取用方式、版本規則、支援的系統版本與實測方式都依該規格；
  實測方式由 FR-027 擴充。
- `images` 需要在容器啟動時呼叫金鑰產生步驟（FR-016）。
- `infra` 建立的 Ubuntu VM 原本就有自己的使用者，執行一鍵基準後會多出 `bigred`；`infra` 應在首次開機時帶入密碼，
  否則會使用公開預設值。
- 已知風險：改掉預設密碼之前，連得到主機的人都能以該帳號登入。這是維護者接受的決定。
- 留給 plan 的項目：常用工具清單、MKS 儀表板的內容與擴充方式、等待 cloud-init 的時限。
- 沒有延後決定的項目。
