# Feature Specification: Linux 開發工具

**Feature Branch**: `004-linux-dev-tools`

**Created**: 2026-12-29

**Status**: Draft

**Input**: User description: "在 Alpine 與 Ubuntu 上安裝程式語言執行環境與開發工具；內容依 2026-12-29 維護者確認的決定摘要。"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - 安裝兩個發行版共有的開發工具 (Priority: P1)

執行的人在 Alpine 或 Ubuntu 上安裝需要的工具，兩邊得到一致的版本，裝好就能使用。

**Why this priority**: 涵蓋兩個發行版，`images` 建置映像時也會取用其中的 go-task。

**Independent Test**: 在兩個發行版的全新環境各自安裝每個工具，執行版本指令並比對兩邊結果。

**Acceptance Scenarios**:

1. **Given** 全新的 Alpine 與 Ubuntu，**When** 用同一版 provision 安裝 Node.js，**Then** 兩邊是同一個長期支援主版，
   npm 可用，且不顯示 fund 與 audit 訊息。
2. **Given** 沒有 Node.js 的機器，**When** 安裝 Gemini CLI，**Then** 自動補齊 Node.js，並安裝這一版 provision 固定的 Gemini CLI 版本。
3. **Given** 全新的機器，**When** 安裝 OpenJDK 11、OpenJDK 8 或 go-task，**Then** 該工具可執行；go-task 另有 bash 補全。
4. **Given** 已安裝其中一版 OpenJDK 的機器，**When** 安裝另一版，**Then** 兩版都可執行，預設的 `java` 不變，輸出說明目前的預設。
5. **Given** 正在建置 Alpine 映像，**When** 安裝 go-task，**Then** 工具與補全已就位，整體回報成功。
6. **Given** 全新的 Alpine 與 Ubuntu，**When** 用同一版 provision 安裝 go-task 與 Gemini CLI，**Then** 兩邊的版本相同。

---

### User Story 2 - 安裝只在 Ubuntu 提供的開發環境 (Priority: P2)

執行的人在 Ubuntu 上安裝 Go、Python 3，或編譯 Hadoop 原生程式碼所需的建置工具。

**Why this priority**: 只有 Ubuntu 使用者需要，不影響兩個發行版共有的工具。

**Independent Test**: 在每個支援的 Ubuntu 版本安裝後，以新登入的 shell 編譯一個 Go 程式、安裝一個含 C 擴充的 Python 套件，並確認建置工具可執行。

**Acceptance Scenarios**:

1. **Given** 全新的 Ubuntu，**When** 安裝 Go，**Then** 任何使用者重新登入後都能直接執行 Go。
2. **Given** 全新的 Ubuntu，**When** 安裝 Python 3，**Then** `python` 與 `pip` 在任何 shell 都能執行，全系統 pip 設定已就位，
   且在虛擬環境中可安裝含 C 擴充的套件。
3. **Given** 全新的 Ubuntu，**When** 安裝 Hadoop 建置工具，**Then** 編譯所需的工具與開發函式庫（含 maven、ant）都已依清單安裝。
4. **Given** 已安裝 Python 3 的 Ubuntu，**When** 在虛擬環境以外以 pip 安裝套件，**Then** 被拒絕，系統的 Python 套件不變。

---

### User Story 3 - 在已有舊版本的機器上更新 (Priority: P2)

執行的人用新版 provision 重跑，工具更新到新的固定版本；版本沒變時不重複安裝。

**Why this priority**: 更新是第一次安裝之後最常發生的情況。

**Independent Test**: 先安裝別的版本，再執行兩次，核對輸出、最後版本與是否留下備份。

**Acceptance Scenarios**:

1. **Given** 已有別的版本，**When** 執行，**Then** 換成目標版本，輸出寫明原本的版本，且不留下備份。
2. **Given** 已是目標版本，**When** 執行，**Then** 標明「略過」，不更動任何檔案。
3. **Given** 下載的檔案與校驗碼不符，**When** 安裝，**Then** 停止並回報失敗，原有的安裝不變。

### Edge Cases

- 下載的檔案與校驗碼不符：停止並回報失敗，原有的安裝不變。
- 呼叫端嘗試指定工具版本：不支援；要換版本就換 provision 的版本。
- 在 Alpine 執行只有 Ubuntu 提供的項目：在改動系統之前就拒絕。
- 重跑 Python 3 或 Go 的設定：命令與路徑不重複加入。
- 已有別的主版的 Node.js：換成目標主版並寫明原本的版本。

## Requirements *(mandatory)*

### Functional Requirements

**兩個發行版共有**

- **FR-001**: 系統 MUST 能在 Alpine 與 Ubuntu 上安裝 Node.js 與 npm，並關閉 npm 的 fund 與 audit 訊息。
- **FR-002**: Alpine 與 Ubuntu MUST 使用同一個 Node.js 長期支援主版；小版本可以跟隨套件庫。
- **FR-003**: 系統 MUST 能在 Alpine 與 Ubuntu 上安裝 Gemini CLI，版本固定在這一版 provision 驗證過的版本，並自動補齊 Node.js。
  MUST 比對校驗碼；以 npm 安裝時，相依套件的版本也 MUST 固定。
- **FR-004**: 系統 MUST 能在 Alpine 與 Ubuntu 上安裝 OpenJDK 11 與 OpenJDK 8，兩版 MUST 可並存。
  主機沒有預設的 `java` 時使用這次安裝的版本；已有預設時 MUST NOT 更動，並說明目前的預設。
- **FR-005**: 系統 MUST 能在 Alpine 與 Ubuntu 上安裝 go-task 與它的 bash 補全。

**只有 Ubuntu**

- **FR-006**: 系統 MUST 能安裝 Go，並讓所有使用者登入後都能直接使用。
- **FR-007**: 系統 MUST 能安裝 Python 3、pip 與編譯 C 擴充所需的套件，並提供 `python`、`pip` 命令與全系統 pip 設定。
  - `python` 與 `pip` MUST 在任何 shell 都能執行，不只是互動 shell 的別名。
  - 全系統 pip 設定指連線逾時與套件索引網址。
  - MUST 保留系統 Python 的套件保護，不允許直接安裝到系統；MUST 提供建立虛擬環境所需的套件。
- **FR-008**: 系統 MUST 能安裝編譯 Hadoop 原生程式碼所需的建置工具與開發函式庫，包含 maven 與 ant。
  套件清單由 plan 列出，驗證時逐項確認。

**版本**

- **FR-009**: 固定版本的工具 MUST 只在一處定版本，Alpine 與 Ubuntu MUST 安裝同一版，呼叫端 MUST NOT 覆寫。
- **FR-010**: 已是目標版本時 MUST 標明「略過」；是別的版本時 MUST 換成目標版本並寫明原本的版本，不留備份。
- **FR-011**: 直接下載的檔案 MUST 固定版本並比對校驗碼，比對通過前 MUST NOT 更動原有的安裝。

**不包含**

- MinIO Client：上游已封存，不再有安全更新。

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 在每個支援版本的全新環境中，每個工具安裝後 100% 可由新登入的使用者執行。
- **SC-002**: 用同一版 provision 安裝時，兩個發行版的固定版本工具 100% 同版，Node.js 100% 同主版。
- **SC-003**: 重跑同一版 provision 時，固定版本的工具被重新安裝的次數為 0。
- **SC-004**: 更新工具後，留下的舊版本備份數量為 0。

## Assumptions

- 依賴 `specs/001-access-release-verify`（取用、版本、實測方式）與 `specs/002-linux-system-settings`（基礎系統與套件來源）；
  與 `specs/003-linux-container-k8s` 互不依賴。
- Node.js 的主版 MUST 是 Alpine 穩定版套件庫提供的主版，且仍在主要支援期內的長期支援版本。
- OpenJDK、Python 3 與 Hadoop 建置工具由套件庫安裝，版本跟隨套件庫。
- 留給 plan 的項目：Node.js 主版、Hadoop 建置套件清單、第三方套件庫的簽章金鑰。
- 沒有延後決定的項目。
