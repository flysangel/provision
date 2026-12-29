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
- [ ] Requirements are testable and unambiguous
- [x] Success criteria are measurable
- [x] Success criteria are technology-agnostic (no implementation details)
- [ ] All acceptance scenarios are defined
- [ ] Edge cases are identified
- [x] Scope is clearly bounded
- [ ] Dependencies and assumptions identified

## Feature Readiness

- [ ] All functional requirements have clear acceptance criteria
- [ ] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001 與 002 審查：10 項成立，6 項不成立。先前的勾選是腳本一次打勾，
不是審查結果，以這次為準。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases；R 開頭的建議會改變或新增規則，
D 開頭的只補清楚定義或情境。建議都還沒有寫入 `spec.md`。標「查證」的是 2026-12-30 查詢上游得到的結果，「舊專案」指重生前的腳本。

### 不成立的項目

**Requirements are testable and unambiguous**

- FR-004：遠端桌面使用者的預設名稱沒有寫，與一定會建立的 `bigred` 是不是同一個帳號也沒有寫（R1）。
- FR-005：沒有說明帶入的密碼等於預設值時是否提醒，也沒有定義圖形桌面的登入怎麼提醒（R2）。
- FR-010：「一批用不到的桌面捷徑」沒有清單，無法驗證（D1）。
- FR-011、FR-013：受管原則、強制安裝的擴充功能與 VS Code 擴充功能沒有清單（D1）。
- FR-011 與 FR-016：受管原則會套用到全部使用者，包含已有設定的使用者；是否算更動個人設定沒有說明（D2）。
- FR-014：IntelliJ IDEA Community 已不是獨立產品（R3）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 判斷 | 缺什麼 | 建議 |
|---|---|---|---|
| 001 | 有（US1-1） | | |
| 002 | 無 | 沒有確認一鍵基準已套用 | D3 |
| 003 | 無 | LXQt 的安裝器與 XFCE 的 Firefox 都沒有 | D3 |
| 004 | 部分 | US1-2 沒有確認可使用 sudo | R1、D3 |
| 005 | 部分 | US1-3、US1-4；沒有「帶入密碼重跑」與「改掉後不再提醒」 | R2 |
| 006 | 部分 | US2-1 有列出，沒有確認從選單開啟；示範腳本是否列出沒有寫 | D4 |
| 007 | 有（US2-1、US2-2） | | |
| 008 | 有（US2-3） | | |
| 009 | 有（US2-4） | | |
| 010 | 無 | | D1 |
| 011 | 無 | US3-1 只確認可開啟，沒有受管原則 | D1、D2 |
| 012 | 有（US3-5、US3-6） | | |
| 013 | 部分 | US3-2、US3-3 有預設設定，沒有字型與擴充功能 | D1 |
| 014 | 有（US3-1） | | |
| 015 | 部分 | 沒有 zh-TW 介面與說明 | D5 |
| 016 | 部分 | 只有 Chrome 與 VS Code，沒有桌面本身的設定 | D5 |
| 017 | 無 | | D5 |
| 018 | 無 | | D5 |
| 019 | 無 | | D5 |

**User scenarios cover primary flows**

- 舊的 `images` 以 LXQt 腳本建置遠端桌面映像；容器內安裝只在 Edge，沒有情境（D6）。

**Edge cases are identified**

- 沒有涵蓋：指定的使用者名稱是 `root` 或既有的系統帳號（R1）；一鍵基準最後套用 netplan，之後還要下載桌面套件，連線可能剛好中斷（D7）。

**Dependencies and assumptions identified**

- Assumptions 說明會多出 `bigred`，但沒有指出後果：即使帶入了桌面使用者的密碼，主機仍有一個使用公開預設密碼的管理帳號（R1）。
- 清單類的內容與第三方套件庫沒有列為留給 plan 的項目（D1、D8）。

### 成立的項目與判斷依據

- 無實作細節（兩項）：LXQt、fcitx5、Chrome 等是要安裝的對象本身。使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；
  必填章節完整；沒有 [NEEDS CLARIFICATION]。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都可計數，並有對應的 FR。
- 範圍：只限 Ubuntu，軟體逐項列出。

### 與 constitution 和其他規格的一致性

- **密碼規則比 002 FR-007 少**：缺少「目前密碼等於預設值就提醒」、「串接時提醒在整趟最後」與「密碼不出現在輸出」。
- **原則 III**：提醒 MUST 在「該帳號每次登入時」出現；遠端桌面不會顯示文字登入訊息，要另外處理。
- **原則 IX 與 FR-018**：Chrome 從 Google 的簽章套件庫安裝時屬於「套件庫」，不必列為例外；直接下載最新的 `.deb` 才需要。
  強制安裝的 Chrome 擴充功能與 VS Code 擴充功能會自動更新，無法固定版本，也應列入例外清單。
- **IntelliJ**：查證 JetBrains 從 2025.3 起只提供單一產品；GitHub `JetBrains/intellij-community` 仍發佈開放原始碼版的
  `idea-2026.3.2.tar.gz`，並有 SHA256。內容是否等同原本的 Community 待實測確認。
- 查證 xrdp、LXQt、XFCE、fcitx5-chewing、gpicview、VLC 與 LibreOffice 在三個 Ubuntu 版本都有套件。26.04 能否以 xrdp 登入仍待實測確認。

### 建議修改：會改變或新增規則（待維護者決定）

- **R1（FR-004、US1-2）** 「遠端桌面使用者預設是 `bigred`，與一鍵基準建立的是同一個帳號。呼叫端指定其他名稱時才另外建立；
  此時 `bigred` 的密碼仍依 002，可分別帶入。名稱是 `root` 或既有的系統帳號時，MUST 在改動系統之前停止。」
- **R2（FR-005）** 改為：「密碼規則 MUST 與 002 的 FR-007、FR-008 相同；登入另外包含遠端桌面，提醒 MUST 顯示在圖形桌面上。」
  新增情境：「帶入等於預設值的密碼時仍會提醒」；「改掉密碼後再以遠端桌面登入，不再提醒」。007 也要套用同一規則。
- **R3（FR-014）** 「IntelliJ IDEA Community」改為「IntelliJ IDEA 的開放原始碼版（JetBrains 在 GitHub 發佈的建置）」，並從 Assumptions 移除該項。

### 建議修改：只補清楚定義或情境

- **D1（FR-010、FR-011、FR-013）** 「隱藏的捷徑、Chrome 受管原則與擴充功能、VS Code 擴充功能的清單由 plan 列出並經維護者確認，驗證時逐項確認。」
- **D2（FR-016）** 「Chrome 受管原則是整台機器的設定，套用到全部使用者，不算個人設定。」
- **D3（US1-1、US1-2）** 加上「一鍵基準已套用；LXQt 的選單有勾選安裝器，XFCE 有 Mozilla 來源的 Firefox」與「該使用者可使用 sudo」。
- **D4（FR-006）** 「示範腳本 MUST NOT 列出。」US2-1 的「開啟」改為「從選單開啟」。
- **D5（US3 新增情境）** 「LibreOffice 的介面與說明為 zh-TW」；「已有桌面設定的使用者重跑後不變」；「校驗碼不符時停止，原有的安裝不變」；
  「已是目標版本標明『略過』，別的版本換成目標版本並寫明原本的版本，不留備份」；「只提供最新版的軟體都列在例外清單」。
- **D6（US1 新增情境）** 「**Given** 正在建置映像，**When** 安裝 LXQt，**Then** 軟體與設定檔已就位，啟動服務標明『略過』，整體回報成功。」
  各執行環境的步驟與宣告依 002 的 FR-025、FR-026。
- **D7（Edge）** 「一鍵基準套用 netplan 後，MUST 等網路恢復才繼續；超過時限時停止並回報失敗。」
- **D8（Assumptions）** 「留給 plan 的項目：D1 的清單、第三方套件庫與簽章金鑰、遠端桌面與注音輸入的自動驗證方式。」

### 建議的 plan-input.md 項目

- [constraint] 密碼以環境變數帶入，不接受命令列參數
- [constraint] 桌面設定、受管原則與勾選安裝器內嵌在 `.sh` 腳本，不改變 001 發佈檔案的範圍
- [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對
- [constraint] 維護工具只用 Python 標準函式庫
- [not-a-constraint] 遠端桌面的自動驗證需要用戶端；維護者的機器有 Xvfb 與 xdotool，沒有 FreeRDP（Ubuntu 24.04 套件庫有）
- [not-a-constraint] 舊專案隱藏的捷徑是 qterminal_drop、qterminal-drop、x11vnc、vim、debian-uxterm、debian-xterm
- [not-a-constraint] 舊的 images 以 LXQt 腳本建置遠端桌面映像，要標示供映像建置使用
- [not-a-constraint] 勾選安裝器讀取 001 產生的 `index.tsv`
