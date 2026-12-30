# Contract: 開發工具腳本

使用者：手動執行的人、`images`、`infra`，以及 005 的腳本。取用方式、結束碼與共同寫法見
[001 的契約](../../001-access-release-verify/contracts/)；拒絕參數、輸出格式與環境的處理沿用
[002 的 scripts](../../002-linux-system-settings/contracts/scripts.md)。

## 腳本與宣告

都宣告 `container`、`system-container` 與 `vm`。

| 腳本 | 發行版 | 做什麼 | 串接 | 供映像建置 | 需求 |
|---|---|---|---|---|---|
| `nodejs.sh` | 兩者 | Node.js 26 與 npm，關閉 fund 與 audit 訊息 | 無 | 否 | FR-001、FR-002 |
| `gemini-cli.sh` | 兩者 | Gemini CLI | `nodejs` | 否 | FR-003 |
| `openjdk-11.sh`、`openjdk-8.sh` | 兩者 | OpenJDK，不更動既有的預設 `java` | 無 | 否 | FR-004 |
| `go-task.sh` | 兩者 | go-task（命令是 `task`）與 bash 補全 | 無 | 是 | FR-005 |
| `go.sh` | Ubuntu | Go 與所有使用者的 `PATH` | 無 | 否 | FR-006 |
| `python3.sh` | Ubuntu | Python 3、pip、虛擬環境與編譯 C 擴充的套件 | 無 | 否 | FR-007 |
| `hadoop-build.sh` | Ubuntu | 編譯 Hadoop 原生程式碼的工具與函式庫 | `openjdk-8` | 否 | FR-008 |

- Alpine 沒有只屬於 Ubuntu 的三支腳本。在 Alpine 指定它們時，入口在執行任何腳本前就停止。
- 沒有版本變數，呼叫端 MUST NOT 指定工具版本；要換版本就換 provision 的版本。

## 輸出

除了 002 的 `成功：`、`略過：` 與 `錯誤：`，下列內容 MUST 出現：

| 情況 | 輸出 |
|---|---|
| 固定版本的工具或 Node.js 主版被更換 | `成功：`，寫明工具、原本的版本與新的版本 |
| 已是目標版本 | `略過：`，寫明版本 |
| 校驗碼不符 | `錯誤：`，寫明工具、預期與實際的校驗碼 |
| 金鑰的指紋不符 | `錯誤：`，寫明來源、預期與實際的指紋 |
| `PATH` 中先找到別處的 `node` | `錯誤：`，寫明位置 |
| 其他來源檔已有同一個 NodeSource 來源 | `錯誤：`，寫明檔案 |
| 執行任一支 OpenJDK 腳本 | 目前預設的 `java` 與版本；保留既有預設時說明沒有更動 |
| 第一次寫入 Go 的 `PATH` 設定 | 說明重新登入後生效 |

## 使用上的限制

- **預設的 java**：保留既有預設時會把它固定。要改用另一版時，Ubuntu 用 `update-alternatives --config java`；
  Alpine 修改 `/usr/lib/jvm/forced-jvm` 的連結後執行 `apk fix --reinstall java-common`。
- **Hadoop**：預設的 `java` 不是 8 時，編譯前設定 `JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64`。
  22.04 的 Protocol Buffers 比 Hadoop 3.4.2 要求的舊，見 [research.md](../research.md) R9。
- **pip**：在虛擬環境以外安裝套件會被拒絕。22.04 的 `pip download` 也需要虛擬環境。
- **Gemini CLI**：不會自動更新；登入與金鑰由使用者自己處理，腳本不寫入任何憑證。

## 共用函式檔

| 檔案 | 提供 |
|---|---|
| `lib/dev-tools.sh` | 固定版本的表、讀取目前版本、下載比對、取代單一執行檔或整個目錄 |
| `lib/nodejs.sh` | `PROVISION_NODEJS_MAJOR`、決定動作、比對金鑰指紋、npm 全域設定 |
| `lib/java.sh` | 讀取目前的預設 `java`、安裝前固定、安裝後確認 |

載入方式與離線檢查的規則沿用 002：函式檔不得載入其他函式檔，腳本自己載入需要的每一個，且 `lib/system.sh` 在前。

## 案例的寫法

格式與流程沿用 [002 的 test-cases](../../002-linux-system-settings/contracts/test-cases.md)，不增加欄位。

- 前置腳本修改 `$PROVISION_TEST_SET/lib/dev-tools.sh` 造成校驗碼不符，MUST NOT 修改 repo 內的檔案。
- 驗證腳本把 `$PROVISION_TEST_SET/lib/` 的檔案當成文字讀取期望的版本，MUST NOT 載入它，也 MUST NOT 另寫一份版本。
- 會改動系統的檢查（編譯、安裝套件）以 `logins` 執行，驗證腳本只讀 `login-<name>.txt`。
- `state:` 行放版本與設定檔的雜湊；MUST NOT 放家目錄的內容。
