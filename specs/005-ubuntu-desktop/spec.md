# Feature Specification: Ubuntu 桌面環境與桌面軟體

**Feature Branch**: `005-ubuntu-desktop`

**Created**: 2026-12-29

**Status**: Draft

**Input**: User description: "在 Ubuntu 上安裝可遠端登入的桌面、桌面勾選安裝器與桌面軟體；內容依 2026-12-29 維護者確認的決定摘要。"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - 建立可遠端登入的桌面 (Priority: P1)

執行的人在 Ubuntu 上安裝 LXQt 或 XFCE 桌面，之後用遠端桌面連線登入，得到可輸入注音、顯示中文的桌面。

**Why this priority**: 桌面是其他桌面軟體的使用環境，`images` 的遠端桌面映像也取用它。

**Independent Test**: 在每個支援的 Ubuntu 版本安裝其中一種桌面，從另一台機器以遠端桌面登入，輸入注音並顯示中文。

**Acceptance Scenarios**:

1. **Given** 全新的 Ubuntu，**When** 安裝 LXQt 或 XFCE，**Then** 可用遠端桌面登入，桌面能顯示中文並以注音輸入；
   一鍵基準設定已套用。LXQt 的選單有勾選安裝器，且用不到的捷徑沒有出現；XFCE 有 Mozilla 來源的 Firefox。
2. **Given** 帶入使用者名稱與密碼，**When** 安裝桌面，**Then** 以帶入的值建立遠端桌面使用者，且該使用者可使用 sudo。
3. **Given** 沒有帶入使用者名稱與密碼，**When** 安裝桌面，**Then** 遠端桌面使用者是 `bigred`，使用公開預設密碼，結尾與該使用者每次登入時提醒更改，直到改掉為止。
4. **Given** 該使用者已存在，**When** 不帶密碼重跑，**Then** 密碼不變。
5. **Given** 沒有遠端桌面使用者的主機，**When** 帶入等於公開預設值的密碼安裝，**Then** 結尾與每次登入時仍會提醒。
6. **Given** 仍在使用預設密碼，**When** 使用者改掉密碼後再以遠端桌面登入，**Then** 不再提醒。
7. **Given** 該使用者已存在，**When** 帶入密碼重跑，**Then** 密碼更新為帶入的值。
8. **Given** 正在建置映像，**When** 安裝 LXQt，**Then** 軟體與設定檔已就位，啟動服務標明「略過」，整體回報成功。

---

### User Story 2 - 從桌面勾選要安裝的項目 (Priority: P2)

桌面使用者從選單開啟勾選安裝器，看到可用的腳本，勾選多項後一次執行，最後看到每一項的結果。

**Why this priority**: 讓不使用指令列的人也能安裝軟體，但需要先有桌面。

**Independent Test**: 分別在安裝時有指定與沒有指定版本的情況下開啟安裝器；勾選三項，其中一項會失敗，核對結果清單。

**Acceptance Scenarios**:

1. **Given** 安裝時指定了版本，**When** 日後從選單開啟安裝器，**Then** 列出該版本的腳本但不含示範腳本，視窗顯示該版本。
2. **Given** 安裝時沒有指定版本，**When** 開啟安裝器，**Then** 使用當時最新的已發佈版本，視窗顯示該版本。
3. **Given** 勾選三項且第二項會失敗，**When** 執行，**Then** 第三項仍會執行，結尾列出每項成功、略過或失敗與原因，整體回報失敗。
4. **Given** 使用者沒有 sudo 權限，**When** 開啟安裝器，**Then** 說明原因並結束，不執行任何項目。

---

### User Story 3 - 安裝桌面軟體且保留個人設定 (Priority: P2)

執行的人安裝瀏覽器、編輯器或其他桌面軟體。還沒有設定的使用者得到預設設定，已經有設定的使用者不受影響。

**Why this priority**: 軟體可逐一安裝，重跑時不能讓使用者遺失資料。

**Independent Test**: 準備一個已有瀏覽器書籤與編輯器設定的使用者和一個新使用者，安裝後重跑，比對兩者的設定。

**Acceptance Scenarios**:

1. **Given** 全新的 Ubuntu 桌面，**When** 安裝任一桌面軟體，**Then** 可從選單開啟。
2. **Given** 使用者已有 Chrome 或 VS Code 的設定，**When** 安裝或重跑，**Then** 該使用者的設定不變，並標明「略過」。
3. **Given** 使用者還沒有設定，**When** 安裝，**Then** 放入預設設定。
4. **Given** 明確指定要重設，**When** 執行，**Then** 使用者的設定換成預設設定。
5. **Given** 沒有特別指定，**When** 安裝 Chrome，**Then** 維持正常的網站憑證檢查。
6. **Given** 明確指定忽略憑證錯誤，**When** 安裝 Chrome，**Then** 加上忽略的設定並顯示警告。
7. **Given** 全新的 Ubuntu 桌面，**When** 安裝 Chrome 或 VS Code，**Then** 受管原則、擴充功能與字型都與清單相符。
8. **Given** 全新的 Ubuntu 桌面，**When** 安裝 LibreOffice，**Then** 介面與說明為 zh-TW。
9. **Given** 使用者已有桌面設定，**When** 重跑桌面安裝，**Then** 該使用者的設定不變，並標明「略過」。
10. **Given** 下載的檔案與校驗碼不符，**When** 安裝，**Then** 停止並回報失敗，原有的安裝不變。
11. **Given** 固定版本的軟體已是目標版本或是別的版本，**When** 執行，**Then** 前者標明「略過」；後者換成目標版本並寫明原本的版本，不留備份。
12. **Given** 只提供最新版的軟體，**When** 核對例外清單，**Then** 每一個都已列入並說明理由。

### Edge Cases

- 在非 Ubuntu 或不支援的版本上執行：在改動系統之前就拒絕。
- 開啟勾選安裝器時無法連網：說明原因並結束，不顯示空白清單。
- 上游只提供最新版的軟體：依例外清單安裝，結尾寫明實際安裝的版本。
- 固定版本的下載與校驗碼不符：停止並回報失敗，原有的安裝不變。
- 在容器內安裝桌面：軟體與設定檔照樣就位，需要服務管理程式的步驟標明「略過」。
- 帶入的使用者名稱是 `root` 或既有的系統帳號：在改動系統之前停止並回報失敗。
- 一鍵基準設定套用 netplan 後網路短暫中斷：等網路恢復才繼續；超過時限時停止並回報失敗。

## Requirements *(mandatory)*

### Functional Requirements

**桌面環境**

- **FR-001**: 系統 MUST 能安裝 LXQt 桌面與 XFCE 桌面，兩者都 MUST 包含遠端桌面服務、fcitx5 注音輸入法、中文字型，
  以及桌面與輸入法設定。
- **FR-002**: 安裝桌面前 MUST 先套用 Ubuntu 的一鍵基準設定。
  各執行環境要做的步驟依 `specs/002-linux-system-settings` 的 FR-025，宣告的環境依它的 FR-026。
- **FR-003**: LXQt MUST 另外安裝勾選安裝器；XFCE MUST 另外安裝 Mozilla 來源的 Firefox。
- **FR-004**: 系統 MUST 建立可使用 sudo 的遠端桌面使用者，名稱與密碼 MUST 可由呼叫端覆寫。
  - 預設是 `bigred`，與一鍵基準設定建立的是同一個帳號；呼叫端指定其他名稱時才另外建立。
  - 另外建立時，`bigred` 的密碼仍依 `specs/002-linux-system-settings`，兩個帳號的密碼 MUST 可分別帶入。
  - 名稱是 `root` 或既有的系統帳號時，MUST 在改動系統之前停止。
- **FR-005**: 遠端桌面使用者的密碼規則 MUST 與 `specs/002-linux-system-settings` 的 FR-007、FR-008 相同；
  登入另外包含遠端桌面，此時提醒 MUST 顯示在圖形桌面上。

**勾選安裝器**

- **FR-006**: 系統 MUST 提供可從桌面選單開啟的勾選安裝器，列出 Ubuntu 可用的腳本，並執行使用者勾選的項目。示範腳本 MUST NOT 列出。
- **FR-007**: 安裝時有指定版本時 MUST 一直使用該版本；沒有指定時 MUST 在每次開啟時使用最新的已發佈版本。
  視窗 MUST 顯示目前使用的版本。
- **FR-008**: 一次執行多項時，一項失敗 MUST NOT 影響其他項目；結尾 MUST 列出每項成功、略過或失敗與原因，
  有任何失敗 MUST 整體回報失敗。
- **FR-009**: 使用者沒有 sudo 權限時 MUST 說明原因並結束。
- **FR-010**: 勾選安裝器 MUST 把「確定的清單」中的桌面捷徑從選單隱藏，驗證時逐項確認。

**桌面軟體**

- **FR-011**: 系統 MUST 能安裝 Google Chrome 並套用受管原則（含強制安裝的擴充功能）。
  原則與擴充功能 MUST 與「確定的清單」相同，驗證時逐項確認。
- **FR-012**: Chrome MUST 預設維持正常的網站憑證檢查；只有呼叫端明確指定時才忽略憑證錯誤，且 MUST 顯示警告。
- **FR-013**: 系統 MUST 能安裝 VS Code、繁體中文字型與擴充功能，並提供編輯器、預覽樣式與介面語系的預設設定。
  擴充功能 MUST 與「確定的清單」相同，驗證時逐項確認。
- **FR-014**: 系統 MUST 能安裝 IntelliJ IDEA 的開放原始碼版（JetBrains 在 GitHub 發佈的建置）、GitKraken、Lens、Postman、
  gpicview 與 VLC。
- **FR-015**: 系統 MUST 能安裝 LibreOffice，包含 zh-TW 語言包與說明。

**設定與版本**

- **FR-016**: Chrome、VS Code 與桌面的預設設定 MUST 只放給還沒有設定的使用者；已有設定的 MUST NOT 更動並標明「略過」，
  只有呼叫端明確指定時才重設。Chrome 受管原則是整台機器的設定，套用到全部使用者，不算個人設定。
- **FR-017**: 固定版本的軟體 MUST 只在一處定版本，呼叫端 MUST NOT 覆寫；直接下載的檔案 MUST 比對校驗碼。
- **FR-018**: 上游只提供最新版的軟體（例如 GitKraken、Postman、Chrome，以及 Chrome 與 VS Code 的擴充功能）MUST 列入例外清單並說明理由。
- **FR-019**: 固定版本的軟體已是目標版本時 MUST 標明「略過」；是別的版本時 MUST 換成目標版本並寫明原本的版本，不留備份。

### 確定的清單

維護者已於 2026-12-30 確認；增減項目要先修改本規格。

**從選單隱藏的捷徑（FR-010，只限 LXQt）**

| 捷徑 | 用途 | 隱藏的理由 |
|---|---|---|
| `qterminal-drop` | 下拉式終端機 | 與一般終端機重複 |
| `vim` | 文字編輯器 | 在終端機內使用，不需要圖示 |
| `debian-uxterm`、`debian-xterm` | xterm 終端機 | 與預設終端機重複 |

系統上沒有的捷徑視為已隱藏。

**Chrome 受管原則（FR-011）**

| 原則 | 值 | 用途 |
|---|---|---|
| `DefaultBrowserSettingEnabled` | 啟用 | 啟動時檢查是否為預設瀏覽器 |
| `MetricsReportingEnabled` | 停用 | 不回傳使用統計 |
| `PromotionsEnabled` | 停用 | 不顯示推廣內容 |
| `HideWebStoreIcon` | 啟用 | 隱藏商店圖示 |
| `ExtensionInstallForcelist` | 下一個表格的擴充功能 | 自動安裝擴充功能 |

**Chrome 擴充功能（FR-011）**

| 擴充功能 | 識別碼 | 用途 |
|---|---|---|
| AdGuard AdBlocker | `bgnkhhnnamicmpeenaelnjfhikgbkllg` | 擋廣告 |

它會安裝給機器上的所有使用者，使用者不能自行移除，並能讀取瀏覽的網頁。

**VS Code 擴充功能（FR-013）**

| 擴充功能 | 用途 |
|---|---|
| `MS-CEINTL.vscode-language-pack-zh-hant` | 繁體中文介面 |
| `foxundermoon.shell-format` | shell 格式化 |
| `DavidAnson.vscode-markdownlint` | Markdown 檢查 |
| `shd101wyy.markdown-preview-enhanced` | Markdown 預覽 |
| `redhat.vscode-yaml` | YAML 編輯；預設設定關閉它的遙測 |
| `exiasr.hadolint` | Dockerfile 檢查；需要另外安裝 `specs/003-linux-container-k8s` 的 hadolint 才會有檢查結果 |

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 在每個支援的 Ubuntu 版本上，安裝任一種桌面後 100% 能以遠端桌面登入並輸入中文。
- **SC-002**: 重跑任何桌面或桌面軟體的安裝後，既有使用者的個人設定被更動的次數為 0（明確指定重設除外）。
- **SC-003**: 勾選多項執行時，100% 的項目都有明確的結果（成功、略過或失敗）。
- **SC-004**: 沒有明確指定時，安裝後的 Chrome 100% 會對憑證有問題的網站顯示警告。
- **SC-005**: 列在 FR-011 到 FR-015 的每個軟體，安裝後都能從桌面選單開啟。

## Assumptions

- 依賴 `specs/001-access-release-verify`（取用、版本、Ubuntu 腳本索引、實測方式）與 `specs/002-linux-system-settings`
  （一鍵基準設定、基礎系統、套件來源）。
- 因為先套用一鍵基準設定，指定其他遠端桌面使用者時，主機仍會有 `bigred` 使用者。
- 已知風險：改掉預設密碼之前，連得到遠端桌面的人都能以該帳號登入。這與 `specs/002-linux-system-settings` 已接受的風險相同。
- 留給 plan 的項目：第三方套件庫與簽章金鑰、等待網路恢復的時限，以及遠端桌面與注音輸入的自動驗證方式。
- 沒有延後決定的項目。
