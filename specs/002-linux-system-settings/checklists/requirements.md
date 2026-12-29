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
- [ ] All acceptance scenarios are defined
- [ ] Edge cases are identified
- [ ] Scope is clearly bounded
- [ ] Dependencies and assumptions identified

## Feature Readiness

- [ ] All functional requirements have clear acceptance criteria
- [ ] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0 與 001 已完成的約定審查：9 項成立，7 項不成立。先前的勾選是腳本
一次打勾，不是審查結果，以這次為準。US1-3 表示 User Story 1 的第 3 個驗收情境；R 開頭的建議會改變或新增規則，
D 開頭的只補清楚定義或情境，全文在文末。

### 不成立的項目

**Requirements are testable and unambiguous**

- FR-005：「在 VM 上」沒有說明系統容器與實體機怎麼做（R1）；「常用工具」沒有清單（D1）。
- FR-006：「固定 UID」沒有寫值，也沒有說明 `bigred` 已存在但 UID 不同時怎麼做（R5、R6）。
- FR-007：沒有定義「登入」、帶入的密碼剛好等於預設值時怎麼算，以及由一鍵基準串接時「執行結尾」是哪裡（R8）。
- FR-010：記憶體不是整數 GB 時如何計算、已有 swap 時怎麼做都沒有說明（R7）。
- FR-012：「持續校時」沒有可讀回的判定方式（D8）。
- FR-015、FR-016：「真正的機器」與「建置映像時」沒有判斷依據（R1）。
- FR-017：「管理群組」沒有寫明是哪個群組（D9）。
- FR-019：等待 cloud-init 與套件管理沒有上限（R10）。
- FR-020、FR-023：鍵盤配置、校時伺服器與鏡射站沒有寫值（R5）。
- FR-022：沒有說明 Ubuntu 是否啟用 backports（R11）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 判斷 | 缺什麼 | 建議 |
|---|---|---|---|
| 001 | 部分 | US1-1 沒有列出基礎系統初始化 | D1 |
| 002 | 有（US1-2） | | |
| 003 | 有（US1-1） | 完成後 swap 為停用，即可判定沒有啟用 swap | |
| 004 | 部分 | 只有 swap、時區、校時、套件來源與 DNS 的情境，沒有「每一項」 | D2 |
| 005 | 無 | 登入訊息、工具、guest agent、MKS 儀表板與擴充方式都沒有 | D1 |
| 006 | 部分 | US2-1 沒有確認 UID；UID 被占用只在 Edge Cases | R5、R6 |
| 007 | 部分 | 沒有「第一次建立時就帶入密碼」 | D3 |
| 008 | 有（US2-3、US2-4） | | |
| 009 | 有（US4-2） | | |
| 010 | 有（US4-1） | 定義問題見上 | R7 |
| 011 | 部分 | 沒有 ICMP redirect | D4 |
| 012 | 有（US1-1、US1-3、US4-3） | 定義問題見上 | D8 |
| 013 | 部分 | 只有啟用服務，沒有確認開機腳本真的執行 | D5 |
| 014 | 無 | US1-1 只寫「設好 SSH」，四項設定都沒有 | D6 |
| 015 | 有（US3-1、US3-2） | 定義問題見上 | R1 |
| 016 | 有（US3-3、US3-4） | 只涵蓋 SSH 設定，沒有涵蓋其他會安裝 OpenSSH 的腳本 | R4 |
| 017 | 有（US1-1） | | |
| 018 | 部分 | 沒有停用自動更新 | D7 |
| 019 | 部分 | US1-2 有移除；等待只在 Edge Cases | D10 |
| 020 | 部分 | US1-2 只寫「設好」，沒有 console 與 SSH 的語言 | D11 |
| 021 | 部分 | 沒有網卡位址識別、靜態 IP 範本；沒有改動時不套用只在 Edge Cases | D12 |
| 022 | 無 | US4-3 只確認台灣預設值，沒有確認只啟用穩定來源 | D13 |
| 023 | 有（US4-3） | 定義問題見上 | R5 |
| 024 | 部分 | US4-4 有覆寫，沒有採用 DHCP 的 DNS | D14 |

**User scenarios cover primary flows**

- `images` 建置映像時取用基礎系統、`bigred`、校時、語系、SSH 與 sudo 設定，但只有 SSH 有對應情境（D15）。

**Edge cases are identified**

- 沒有涵蓋：`bigred` 已存在但 UID 不同（R6）、已有 swap 時啟用 swap（R7）、cloud-init 一直不結束（R10）、
  主機沒有其他管理帳號時鎖定 root（R12）。

**Scope is clearly bounded**

- DNS 不在 FR-001 與 FR-002 的項目中；FR-023 只寫 Alpine 的 DNS，FR-024 卻沒有限定發行版，看不出 Ubuntu 是否包含（R9）。

**Dependencies and assumptions identified**

- Assumptions 寫「實測方式都依 001」，但 001 的實測只會在一台全新環境不帶參數地執行、驗證、再執行、再驗證。它不能重開機、
  帶入參數、先建立前置狀態、以使用者登入，或比較兩個容器，因此 US1-3、US2-2 到 US2-4、US3-2、US3-4、US4-1、US4-2、
  US4-4 與 SC-001、SC-003 到 SC-005 都無法完整驗證（R3）。
- 「沒有要留給 plan 的項目」不正確：常用工具清單、儀表板內容與等待時限都要由 plan 決定（D16）。

### 成立的項目與判斷依據

- 無實作細節（兩項）：netplan、cloud-init、swap 等名稱是要設定的對象本身，不是實作方式。
- 使用者價值；非技術讀者（以維護者、下游與手動執行的人能讀懂為準）；必填章節完整；沒有 [NEEDS CLARIFICATION]。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都是可計數的結果並有對應的 FR。能否以現有工具量測見 R3。

### 與 constitution 和 001 的一致性

- 沒有直接矛盾。入口、檔頭、串接與覆寫值的傳遞都能照 001 的約定使用，入口也不會印出參數與環境變數。
- **兩種「略過」不同**：001 的實測結果「略過」表示腳本沒有宣告該環境；002 的「略過」是腳本內某個步驟的輸出。規格沒有說明
  兩者的關係，會讓「步驟全部略過、什麼都沒驗證」的腳本得到「通過」（R2）。
- **可能違反 FR-016 的來源**：Ubuntu 安裝 OpenSSH 伺服器套件時會產生主機金鑰（待實測確認），而舊專案的基礎系統初始化就會安裝它，
  所以只約束 SSH 設定腳本不夠（R4）。
- **附帶檔案**：001 只發佈 `.sh` 檔與索引，入口也只取得指定的腳本。儀表板程式、服務設定與登入訊息不能以獨立的附帶檔案發佈。
- **netplan**：套用時可能中斷 001 的 VM 實測所用的 SSH 連線，工具會把它當成執行失敗；由 plan 處理。

### 建議修改：會改變或新增規則（待維護者決定，尚未寫入 `spec.md`）

- **R1（新增 FR-025：執行環境）** 「系統 MUST 依執行環境決定要做的步驟，不做的步驟 MUST 標明『略過』與原因：
  (1) 沒有服務管理程式在執行（建置映像時與一般容器）：照樣安裝軟體與寫入設定檔；啟動服務、swap、立即套用核心參數、
  移除 cloud-init、套用 netplan、guest agent 與 MKS 儀表板都略過；不產生 SSH 金鑰。
  (2) 系統容器：服務與 SSH 金鑰照做；swap、套用 netplan、guest agent 與 MKS 儀表板略過。
  (3) VM：全部都做。(4) 實體機：除了 guest agent 與 MKS 儀表板，全部都做。」
  FR-015 的「真正的機器」改為「有服務管理程式在執行的環境」；FR-016 的「建置映像時」改為「沒有服務管理程式在執行時」。
- **R2（新增 FR-026：略過與實測）** 「步驟標明『略過』MUST NOT 改變實測結果的種類：該環境應做的部分都正確，且被略過的步驟沒有留下改動，
  才算通過。在某個環境中全部步驟都會略過的腳本 MUST NOT 宣告該環境，實測結果為略過；它被其他腳本串接時，由串接它的腳本的驗證涵蓋。
  有任何步驟只在 VM 才做的腳本 MUST 宣告 VM。」
  新增情境：「**Given** 一支在容器內會略過啟動服務的腳本，**When** 執行容器實測，**Then** 驗證腳本確認軟體與設定檔已就位、服務沒有啟動，
  結果為通過；同一支腳本在 VM 實測中確認服務已啟動。」
- **R3（新增 FR-027：擴充實測）** 「實測 MUST 能為一支腳本定義多個案例，每個案例可指定前置狀態、帶入的值、重開機後再驗證，
  以及以指定使用者登入檢查；也 MUST 能比較同一映像啟動的兩個容器。每個案例都通過，該環境與系統版本才算通過，並由 001 的發佈步驟核對。
  沒有定義案例的腳本，判定方式 MUST 與 001 相同。」
  這會擴充 001 的實測工具與約定文件，不改 001 的 `spec.md`。
- **R4（FR-016）** 改為：「沒有服務管理程式在執行時，本功能的任何腳本結束後 MUST NOT 留下這次產生的使用者金鑰或主機金鑰，
  包含安裝套件時自動產生的；系統 MUST 提供可在容器第一次啟動時呼叫的產生步驟。」
  US3-3 的「執行 SSH 設定」改為「執行 SSH 設定或基礎系統初始化」。
- **R5（補上固定值，取自舊專案）** FR-006 的 UID 為 1001；FR-020 的鍵盤為 US；FR-023 的校時伺服器為 `tock.stdtime.gov.tw`，
  NCHC 鏡射站為 `http://free.nchc.org.tw/ubuntu/`。US2-1 補上「UID 為 1001」。
- **R6（FR-006 補上）** 「`bigred` 已存在但 UID 不同時，MUST 保留原本的 UID 並說明。」這是舊專案的行為。並加入 Edge Cases。
- **R7（FR-010 補上）** 「記憶體 GB 數四捨五入到整數；已有啟用中的 swap 時 MUST 標明『略過』，不改變大小。」並加入 Edge Cases。
  舊專案是無條件捨去，2 GB 的 VM 會因系統回報略少於 2 GB 而得到 3 GB，不是 4 GB。
- **R8（FR-007 補上）** 「只要目前的密碼等於公開預設值，不論是否由呼叫端帶入，都 MUST 提醒；登入指本機 console 與 SSH 的互動登入。
  由一鍵基準設定串接時，提醒 MUST 出現在整趟輸出的最後。密碼 MUST NOT 出現在輸出中；公開預設值除外。」
- **R9（FR-024 補上）** 「DNS 設定只適用於 Alpine，屬於基礎系統初始化；Ubuntu 沿用 DHCP 或 netplan 的設定。
  沒有服務管理程式在執行時，DNS 設定 MUST 標明『略過』，因為它由容器引擎管理。」
- **R10（FR-019 補上）** 「等待 MUST 有時限，超過時 MUST 停止並回報失敗，不移除 cloud-init。」並加入 Edge Cases；時限由 plan 決定。
- **R11（FR-022 補上）** 「Ubuntu 啟用 main、restricted、universe、multiverse 的正式版、updates、security 與 backports。」
  backports 是 Ubuntu 的預設來源，不會自動取代正式版的套件；若維護者認為它不算穩定來源，就從清單移除。
- **R12（FR-017 補上）** 「主機沒有其他可使用 sudo 的帳號時，MUST 停止並回報失敗，不鎖定 root。」並加入 Edge Cases。

### 建議修改：只補清楚定義或情境（待維護者決定，尚未寫入 `spec.md`）

- **D1（FR-001、FR-005）** US1-1 的項目加上「完成基礎系統初始化」。FR-005 補上「常用工具的清單由 plan 列出，驗證時逐項確認」。
  新增情境：「**Given** 完成基礎系統初始化的 VM，**When** 重開機並登入，**Then** 顯示登入訊息、常用工具都可執行、guest agent 執行中，
  tty1 顯示 MKS 儀表板；放入自訂的顯示內容後，儀表板會顯示它。」
- **D2（FR-004）** 新增情境：「**Given** 沒有執行過一鍵基準的主機，**When** 只執行任一項設定，**Then** 該項設定生效，不需先手動執行其他腳本。」
- **D3（FR-007）** 新增情境：「**Given** 沒有 `bigred` 的主機，**When** 帶入非預設的密碼執行，**Then** 能以該密碼登入，且結尾與登入時都不提醒。」
- **D4（FR-011）** 新增情境：「**Given** 全新的 VM，**When** 執行網路設定並重開機，**Then** IPv4 轉送為開啟、ICMP redirect 為關閉、IPv6 為停用。」
- **D5（FR-013）** 新增情境：「**Given** 已啟用開機腳本服務並放入一支開機腳本，**When** 重開機，**Then** 該腳本已執行。」
- **D6（FR-014）** 新增情境：「**Given** 已執行 SSH 設定的主機，**When** 讀回 SSH 的實際設定並嘗試連線，**Then** 客戶端不詢問主機金鑰、
  root 無法登入、使用者環境檔生效，且可使用 ssh-rsa。」
- **D7（FR-018）** 新增情境：「**Given** 已設定 apt 來源的 Ubuntu，**When** 讀回設定，**Then** 自動更新為停用。」
- **D8（FR-012）** 補上：「校時服務 MUST 執行中、開機自動啟動，並使用設定的校時伺服器。」
- **D9（FR-017）** 「管理群組」後補上「（Alpine 為 wheel，Ubuntu 為 sudo）」。
- **D10（FR-019）** 新增情境：「**Given** cloud-init 或套件管理仍在進行，**When** 移除 cloud-init，**Then** 等它結束才移除；重開機後網路仍可連線。」
- **D11（FR-020）** 新增情境：「**Given** 已設定語系的 Ubuntu，**When** 分別從本機 console 與 SSH 登入，**Then** 前者使用 en_US，後者使用 zh_TW。」
- **D12（FR-021）** 新增情境：「**Given** 使用 DHCP 的 netplan 設定，**When** 套用，**Then** 改以網卡位址識別並附上靜態 IP 範本。」
  「**Given** 沒有需要改動的內容，**When** 再執行一次，**Then** 不套用 netplan，並標明『略過』。」
- **D13（FR-022）** 新增情境：「**Given** 不指定任何值，**When** 設定套件來源，**Then** Alpine 只啟用目前穩定版的 main 與 community，
  Ubuntu 沒有啟用 proposed。」「由需要它的腳本自己從 edge 取得」由 003 到 005 驗收。
- **D14（FR-024）** 新增情境：「**Given** 指定採用 DHCP 的 DNS，**When** 設定 DNS 並重開機，**Then** 使用 DHCP 給的值。」
- **D15（`images` 的流程）** User Story 4 說明加上「`images` 建置映像時也逐支取用」，並新增情境：「**Given** 正在建置映像，
  **When** 依序執行基礎系統、`bigred`、校時、語系（只有 Ubuntu）、SSH 與 sudo 設定，**Then** 軟體與設定檔都已就位，
  只有完整系統才有的步驟標明『略過』，整體回報成功。」這些腳本標示為供映像建置使用；Ubuntu 的套件來源設定若被它們串接，也要標示。
- **D16（Assumptions）** 最後一項改為：「留給 plan 的項目：常用工具清單、MKS 儀表板的內容與擴充方式、等待 cloud-init 的時限。」

### `plan-input.md`

需要，建議的項目如下，尚未建立檔案：

- `[constraint]` 密碼以環境變數帶入，不接受命令列參數，避免出現在行程清單
- `[constraint]` 儀表板程式、服務設定與登入訊息等附帶內容內嵌在 `.sh` 腳本，不改變 001 發佈檔案的範圍
- `[constraint]` 擴充實測時，001 示範腳本的判定結果與既有紀錄格式維持相容
- `[constraint]` 維護工具只用 Python 標準函式庫
- `[not-a-constraint]` `images` 目前逐支取用：Ubuntu 的 base、bigred、ntp、locale、sshenv、sudopw；Alpine 的 base、bigred、ntp、sshenv、sudopw
- `[not-a-constraint]` 套用 netplan 可能中斷 VM 實測的 SSH 連線；移除 cloud-init 後，實測用的帳號與網路設定必須仍可使用
