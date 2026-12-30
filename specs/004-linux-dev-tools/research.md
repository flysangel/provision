# Research: Linux 開發工具

**Date**: 2026-12-30 | **Spec**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md)

標「實測」的內容是 2026-12-30 在 Alpine 3.25、Ubuntu 22.04、24.04、26.04 的一般容器得到的結果，用完即丟。
標「查證」的內容是同一天讀取上游套件庫、發佈頁或原始碼的結果。標「舊腳本」的內容來自舊 `provision` repo 的 `package/`。
標「待確認」的內容沒有依據，實作時 MUST 先確認。
標「實作實測」的內容是實作各腳本時，在容器、系統容器與 VM 執行案例得到的結果；三種環境的步驟與結果相同。

## plan-input 逐項對照

執行 plan 前已逐項與 constitution v1.1.0、spec 及其他 [constraint] 項目比對，沒有發現衝突。

| # | 項目 | 比對結果 | 如何遵守或考量 |
|---|---|---|---|
| 1 | [constraint] Node.js 主版以 Alpine 穩定版提供的為準（目前是 26），Ubuntu 使用提供同一主版的上游套件庫 | 與 FR-002、Assumptions 一致 | 主版 26。查證：Alpine 3.25 main 是 26.15.1；NodeSource 的 `node_26.x` 也是 26.15.1。26 是長期支援版，主要支援期到 2027-10-20（R3） |
| 2 | [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對；不執行上游的安裝腳本 | 與原則 IX 一致 | 第三方套件庫只有 NodeSource；比對主金鑰的完整指紋才放入系統，套件來源由腳本自己寫入（R4） |
| 3 | [constraint] 實測沿用 002 的多案例功能，不另外建立一套 | 與 001 的實測方式一致 | 全部使用 `cases/linux/` 的案例，不增加欄位，`tools/` 不修改（R11） |
| 4 | [constraint] 維護工具只用 Python 標準函式庫 | 與原則 X 一致 | `tools/` 不修改，新的單元測試只用標準函式庫；`pyproject.toml` 仍沒有依賴 |
| 5 | [not-a-constraint] go-task 由 images 在 Alpine 建置時取用，要標示供映像建置使用 | 與 US1-5 一致 | 採納。Alpine 與 Ubuntu 的 `go-task.sh` 都標示，兩邊的宣告才一致；其他腳本不標示，因為沒有取用的依據 |
| 6 | [not-a-constraint] Gemini CLI 的 GitHub Release 有 gemini-cli-bundle.zip，可能避開固定 npm 相依套件的問題；能否獨立執行待確認 | 與 FR-003 一致 | 採納。實測：只有 Node.js 26、沒有 npm 套件時，四個系統都能執行 `--version` 與 `--help`（R5） |
| 7 | [not-a-constraint] Ubuntu 22.04 的系統 Python 可能沒有內建的套件保護，要另外以全系統 pip 設定達成；待實測確認 | 與 FR-007 一致 | 採納，實測屬實：22.04 沒有 `EXTERNALLY-MANAGED`，以 `require-virtualenv` 達成（R8） |
| 8 | [not-a-constraint] 舊專案的 Hadoop 套件清單可作起點；舊專案的 Node.js 主版是 22，且執行 NodeSource 的安裝腳本，兩者都不能沿用 | 與 FR-002、FR-008 一致 | 清單以舊專案為起點，再與 Hadoop 3.4.2 的建置文件核對後增減（R9）；Node.js 的兩點都不沿用（R3、R4） |

## R1. 腳本的切分與名稱

- **Decision**: 兩個發行版都有 `nodejs`、`gemini-cli`、`openjdk-11`、`openjdk-8`、`go-task`；只有 Ubuntu 有 `go`、`python3`、`hadoop-build`。
  共 13 支，都宣告三種環境，見 [contracts/scripts.md](./contracts/scripts.md)。
  與舊名稱的對照：`gemini` 為 `gemini-cli`、`openjdk11` 為 `openjdk-11`、`openjdk8` 為 `openjdk-8`、`taskfile` 為 `go-task`、`hadooplib` 為 `hadoop-build`。
- **Rationale**: 改用工具本身的名稱。Alpine 沒有那三支腳本，001 的入口在執行前就會停止，不必另寫檢查。
- **Alternatives considered**: 以參數選工具（違反 002 不接受參數的約定，指紋也只認得腳本路徑）。

## R2. 共用函式的位置

- **Decision**: 新增三個函式檔，不修改 `run.sh` 與既有的 `lib/`：

  | 檔案 | 提供 | 載入它的腳本 |
  |---|---|---|
  | `lib/dev-tools.sh` | 固定版本的表、下載比對、取代檔案或目錄 | `go-task`、`gemini-cli`、`go` |
  | `lib/nodejs.sh` | Node.js 主版、金鑰比對、npm 設定 | `nodejs` |
  | `lib/java.sh` | 讀取與保留預設的 `java` | `openjdk-11`、`openjdk-8` |

- **Rationale**: 工具不加入 003 的 `lib/tools.sh`，因為改它會讓 003 全部工具腳本的紀錄失效，之後兩邊升級也會互相牽連；
  那張表也只處理單一執行檔，而 Go 與 Gemini CLI 是整個目錄。每個工具仍只有一處定版本，符合 FR-009。
- **已知代價**: 下載比對與金鑰比對各有一小段與 003 相似的程式。函式檔不得互相載入，要共用就得修改既有的檔案。
- **Alternatives considered**: 擴充 `lib/tools.sh` 或把共用部分移到 `lib/system.sh`（都會讓既有紀錄失效）。

## R3. Node.js

- **Decision**: 主版 26，寫成 `lib/nodejs.sh` 的一個常數，兩個發行版共用。
  - Alpine：`apk add -u 'nodejs~26' npm`。Ubuntu：NodeSource 的 `node_26.x`，以完整版本字串安裝；npm 含在套件內。
  - 已是 26 的任何小版本就略過套件，不更新小版本；別的主版就換成 26，輸出寫明原本的版本。
  - Ubuntu 更換時同一個指令加上 `npm- libnode-dev-` 與 `--allow-downgrades`。
  - `/usr/bin` 以外另有 `node` 排在 `PATH` 前面時（例如手動放在 `/usr/local/bin`），在改動前停止並說明位置。
- **Rationale**:
  - 查證：Ubuntu 自己的套件是 12、18、22，都不是 26，所以需要上游。
  - 實測：22.04 已裝 Ubuntu 的 `nodejs` 與 `npm` 時，直接安裝上游套件會因 `libnode-dev` 的檔案重複而失敗；
    同時移除上述兩個套件就成功，套件狀態也一致。
  - 實測：Alpine 由 3.22 的 Node.js 22 換成 26 成功。Alpine 已有 `nodejs-current` 時不能同時安裝 `nodejs`；它目前也是 26，
    依主版判斷會略過。別的主版時先移除它。
  - 不刪除別人手動放入的檔案，但也不能回報成功，因為實際執行的仍是那一份。
- **npm 訊息**: 以 `npm config set --location=global fund=false audit=false` 寫入，已是這兩個值就不寫。
  實測：全域設定檔在 Alpine 是 `/etc/npmrc`、Ubuntu 是 `/usr/etc/npmrc`，這個指令會保留檔案內的其他設定。
  - 實作實測：npm 寫入後把這個檔案設為 `0666`，不受 `umask` 影響。一般使用者能改寫它，就能更換 root 使用的套件來源，
    所以寫入後收回其他使用者的寫入權限；重跑時發現權限不對也會修正。之後手動執行同一個指令仍會變回 `0666`。

## R4. NodeSource 套件庫與簽章金鑰（spec 留給 plan）

- **Decision**: 網址與指紋見 [data-model.md](./data-model.md#套件來源只有-ubuntu)。流程沿用 003 的 R4：下載金鑰到暫存目錄，以 `gpg --show-keys` 讀出指紋，
  MUST 剛好一把主金鑰且等於固定的值；來源以 `signed-by` 限定；更新清單失敗時還原原本的來源與金鑰。
- **Rationale**: 查證：上游安裝腳本 `setup_26.x` 使用的 `nodesource-repo.gpg.key` 就是這把金鑰，`node_26.x` 的 `InRelease` 也由它簽署。
  金鑰沒有期限。實測：三個 Ubuntu 版本都能以它更新清單並安裝。指紋取自上游的 HTTPS 網站，沒有找到上游另外公布的指紋。
- 其他來源檔已有同一個 `node_26.x` 時（例如執行過上游的安裝腳本），實測 `apt` 會因 `signed-by` 不同而完全不能讀取來源。
  所以需要安裝時先檢查，有就在改動前停止並寫明檔案；不自行刪除別人的來源。
- **Alternatives considered**: 執行上游的安裝腳本（違反 constraint）；下載 nodejs.org 的壓縮檔（Alpine 使用套件庫，constraint 也指定套件庫）。

## R5. Gemini CLI

- **Decision**: 0.74.1，下載 GitHub Release 的 `gemini-cli-bundle.zip`，先串接 `nodejs`。
  解開到 `/usr/local/lib/gemini-cli/`，`gemini.js` 設為可執行，`/usr/local/bin/gemini` 是指向它的相對連結。Ubuntu 另需 `unzip`，Alpine 用 BusyBox 的。
- **Rationale**: 比對一個檔案就固定了全部內容，不需要 npm 的相依鎖定檔。實測：一般使用者可經由連結執行。
  查證：npm 上的同一版也沒有必要的相依套件，只有選用的 `node-pty` 與 `keytar`。
- **已知差異**: 沒有上述選用套件，互動式終端與系統金鑰圈的功能可能改用替代方式（待確認；不影響安裝與執行）。
- **自動更新**: 查證 0.74.1 的程式：檢查更新要先讀到自己的 `package.json`，壓縮檔的最上層沒有這個檔案，所以不會檢查，也不會自動改用 npm 更新。
  升級版本時 MUST 重新確認這一點，由安裝後的驗證檢查該檔案不存在。
- **已用 npm 全域安裝的舊版**: 新的目錄準備好並比對通過後，以 `npm uninstall -g @google/gemini-cli` 移除，再放入新的，否則會留下兩份。
  實測：Alpine 上移除後，連結與套件目錄都不存在。輸出寫明原本的版本。
- 實作實測：Ubuntu 自己的 npm 以 `/usr/local` 為全域目錄，NodeSource 的以 `/usr` 為全域目錄。換過 npm 後，目前的 npm 看不到舊的那一份，
  所以兩個目錄都檢查，並以 `--prefix` 逐一移除。
- 查版本時使用暫時的 `HOME`，因為實測 `gemini --version` 會在家目錄建立 `.gemini`。
- **Alternatives considered**: 以 npm 安裝並附上鎖定檔（要在 repo 維護鎖定檔，且發佈範圍只有 `.sh`）。

## R6. go-task

- **Decision**: 3.55.0，兩個發行版都下載 GitHub Release 的同一個檔案，安裝為 `/usr/local/bin/task`。
  以 `task --completion bash` 產生 `/usr/local/share/bash-completion/completions/task`，並安裝 `bash-completion`。
- **Rationale**: FR-009 要求同版；查證：Alpine 3.25 的套件是 3.54.0 且命令名稱是 `go-task`，Ubuntu 的版本無法與它一致。
  實測：同一個檔案在四個系統都能執行，補全內容與壓縮檔附的相同（只差結尾換行）。放置位置沿用 003 的 R9。
- Alpine 套件的 `/usr/bin/go-task` 命令名稱不同，不移除。

## R7. OpenJDK

- **Decision**: Ubuntu 為 `openjdk-11-jdk`、`openjdk-8-jdk`；Alpine 為 `openjdk11`、`openjdk8`。安裝前主機已有預設的 `java` 時，先固定目前的預設：
  - Ubuntu：把值在目前預設 JDK 目錄下的 alternatives（`java`、`javac` 等）都以 `update-alternatives --set` 固定。
  - Alpine：建立 `/usr/lib/jvm/forced-jvm`，指向目前的預設；已存在且有效時不改。
  - 已安裝就略過，也不更動預設。結尾一律印出目前預設的 `java`。
- **Rationale**: 實測：兩個發行版都會自動選較新的版本，先裝 8 再裝 11 時預設會由 8 變成 11，違反 FR-004。
  固定後再裝 11，四個系統的預設仍是 8，11 也可用完整路徑執行。
  Alpine 只改 `default-jvm` 沒有用，每次安裝或更新都會重算；`forced-jvm` 是 `java-common` 的觸發腳本提供的方式，實測重裝套件後仍有效。
- 固定的 JDK 被移除時，Ubuntu 會回到自動選擇（實測 24.04）；Alpine 的觸發腳本發現連結失效就改選最新的（查證）。
- 使用含圖形函式庫的完整套件，因為舊腳本如此，且 Alpine 的套件也含圖形函式庫，兩邊才一致。
- **Alternatives considered**: 安裝後再改回來（中途失敗時預設已改變）；`-headless` 套件（與 Alpine 的內容不同）。

## R8. Python 3（只有 Ubuntu）

- **Decision**: 套件為 `python3`、`python3-pip`、`python3-venv`、`python3-dev`、`python-is-python3`、`build-essential`、`libssl-dev`、`libffi-dev`。
  全系統 pip 設定以 `pip config --global set` 寫入 `timeout = 60` 與 `index-url = https://pypi.org/simple`；22.04 另加 `require-virtualenv = true`。
- **Rationale**:
  - `python-is-python3` 提供 `/usr/bin/python`，`python3-pip` 提供 `/usr/bin/pip`（實測三個版本都有），所以不需要舊腳本的 shell 別名。
  - 實測：24.04 與 26.04 有 `EXTERNALLY-MANAGED`，在虛擬環境外安裝會被拒絕；22.04 沒有，pip 22.0.2 也沒有 `--break-system-packages` 選項。
    加上 `require-virtualenv` 後，22.04 在虛擬環境外的 `pip install` 與 `--user` 都被拒絕，`pip list` 與虛擬環境內從原始碼編譯 `markupsafe` 正常。
  - 24.04 起不加這個設定：系統已有保護，保留它自己的說明與例外方式。
  - `pip config` 會保留既有的其他設定。實測它寫入 `/etc/pip.conf`，優先於舊腳本的 `/etc/xdg/pip/pip.conf`。逾時與網址沿用舊腳本的值。
- 實作實測：三個版本、三種環境中，一般使用者與 root 在虛擬環境外的 `pip install` 都被拒絕，系統的套件清單不變。
  `/etc/pip.conf` 可被其他使用者改寫時會收回權限，理由與 R3 的 npm 設定檔相同。
- **已知影響**: 22.04 在虛擬環境外的 `pip download` 也會被拒絕。舊腳本留在 `/etc/bash.bashrc` 的別名不移除，結果相同。

## R9. Hadoop 建置工具（spec 留給 plan）

- **Decision**: 先串接 `openjdk-8`，再安裝 [data-model.md](./data-model.md#hadoop-建置套件只有-ubuntu) 的清單。
- **Rationale**:
  - 清單依 Hadoop 3.4.2 的 `BUILDING.txt`、`packages.json` 與 `libhdfspp` 的 `CMakeLists.txt` 核對。實測：三個 Ubuntu 版本都能解出全部套件。
  - `BUILDING.txt` 要求 JDK 1.8，沒有 JDK 就不能編譯，依原則 VIII 自己補齊。先裝 8 也避免 `maven` 另外帶入系統預設的 JRE（實測：全新系統會帶入 11、21 或 25）。
    主機已有別的預設 `java` 時不更動，編譯時由使用者設定 `JAVA_HOME`。
  - 由舊清單移除 `liblzo2-dev`、`lzop`、`libjansson-dev`、`libkrb5-dev`、`libsasl2-modules-gssapi-mit`、`libsqlite3-dev`、`libtidy-dev`、
    `libxml2-dev`、`libxslt-dev`、`libldap2-dev`、`libgmp3-dev`、`libffi-dev`、`python3-dev`、`python3-setuptools`：上述建置文件都沒有要求。
  - 新增 Boost、Protocol Buffers、Zstandard、ISA-L、PMDK、TI-RPC 與 curl 的開發套件：前兩項是原生程式碼的必要項目，其餘是建置文件或上游清單列出的選用功能。
- 實作實測：22.04 的 Maven 3.6.3 即使不是輸出到終端機，也在版本前後加上顏色控制碼，所以讀版本時不能比對行首。
- **已知限制**: Hadoop 3.4.2 要求 Protocol Buffers 3.21.12；24.04 與 26.04 剛好是這一版，22.04 是 3.12.4，要編譯 C++ 用戶端時需自行安裝。
  Hadoop 的開發版已改為要求 JDK 17，不在這次範圍。沒有實際編譯過 Hadoop（待確認），FR-008 只要求逐項確認清單。

## R10. Go（只有 Ubuntu）

- **Decision**: 1.27.5，下載 `go.dev` 的壓縮檔到 `/usr/local/go`。`/etc/profile.d/provision-go.sh` 把 `/usr/local/go/bin` 放在 `PATH` 前面、`~/go/bin` 放在後面，已有就不重複加入。
- **Rationale**: 三個 Ubuntu 版本的套件是 1.18、1.22、1.26，都不是同一版。放前面才不會被 Ubuntu 的 `/usr/bin/go` 蓋過；家目錄放後面，不會蓋過系統的命令。
  不設定 `GOROOT`，因為 `go` 會自己找到。Ubuntu 的 `golang-go` 不移除。
- 新的 `PATH` 在重新登入後生效，寫在輸出與契約中。
- **Alternatives considered**: 套件庫（版本不一致，也落後）。

## R11. 固定版本的安裝與實測

- **取代 Decision**: 暫存目錄建立在目的地的同一個檔案系統。下載、比對、解開並執行一次確認版本後，才移開舊的、放入新的、刪除舊的；
  單一執行檔直接以改名取代。放入失敗或中斷時還原舊的，成功後不留備份。舊腳本的時間戳備份違反 FR-010，不沿用。
- **校驗碼**: 都是下載後量測的 SHA-256，並與上游公布的值比對，見 [data-model.md](./data-model.md#固定版本的工具)。沒有新的下載例外。
- **實測 Decision**: 案例格式不變。校驗碼不符由前置腳本修改 `PROVISION_TEST_SET` 內的 `lib/dev-tools.sh`；期望的版本以文字讀取同一個檔案，與 003 相同。
  - 編譯 Go 程式、安裝含 C 擴充的套件都以 `logins` 執行，驗證腳本只讀輸出，因為驗證腳本 MUST NOT 改動系統。
  - 沒有服務或核心設定，三種環境的步驟相同；別的版本、校驗碼不符等案例只在容器執行，VM 只驗證全新安裝與登入。
- Ubuntu 的安裝沿用 003 的 R11，一律經由 `provision_install` 或 `provision_apt_get`。

- 實作實測：在 Alpine 以 `su - <使用者> -c` 執行時，Bash 不讀 `/etc/profile`，找不到 `/usr/local/bin` 的命令；真正的登入則正常。
  所以案例先以 root 登入建立使用者，再以該使用者另外登入一次。

- 實測方式的決定：T021 不執行 `tools verify`，改用同一個判定程式，依「環境、腳本、系統版本」分開同時執行，只跑指紋沒有有效紀錄的組合。
  離線檢查與自我檢查另外執行。理由：001 到 003 的內容沒有改變，紀錄仍有效；重跑全部只會更新日期。

## 仍待確認的項目

| 項目 | 何時確認 |
|---|---|
| Gemini CLI 沒有選用套件時的互動功能（R5） | 需要登入帳號，由維護者使用時確認 |
| 以清單實際編譯 Hadoop（R9） | 由維護者需要時確認，不屬於自動驗證 |
