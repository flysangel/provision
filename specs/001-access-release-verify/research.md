# Research: 取用、發佈與驗證

**Date**: 2026-12-29 | **Spec**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md)

標「實測」的內容是 2026-12-29 在維護者的機器（Ubuntu 24.04）上執行指令得到的結果；標「待確認」的內容沒有依據，
實作時 MUST 先確認。

## plan-input 逐項對照

執行 plan 前已逐項與 constitution v1.1.0 及 spec 比對，沒有發現衝突。

| # | 項目 | 比對結果 | 如何遵守或考量 |
|---|---|---|---|
| 1 | [constraint] 目標機器上的腳本與驗證腳本：Linux 用 Bash，Windows 用 Windows PowerShell 5.1 | 與原則 X 一致 | `linux/` 下的腳本、驗證腳本與 `lib/` 都是 Bash。本功能不含 Windows 腳本（FR-005、FR-007），006 才加入 |
| 2 | [constraint] 維護工具用 Python，以 uv 執行；兩者 MUST NOT 成為目標機器的前置 | 與原則 X 一致 | 全部維護工具在 `tools/`，以 `uv run python -m tools` 執行。實測時送進目標環境的只有 shell 檔案（R9） |
| 3 | [constraint] Alpine 與 Ubuntu 共用一支 POSIX sh 入口，補裝 bash 與 curl、決定並印出版本，再執行指定的 Bash 腳本 | 與原則 X 一致 | `linux/run.sh`（R2）。補裝前先檢查平台，符合 FR-025 |
| 4 | [constraint] 版本規則的 Bash 與 PowerShell 實作 MUST 共用同一組測試案例 | 與 FR-005 一致 | 案例是 `tests/cases/version-rules.json`（R4）。Linux 端的實作依第 3 項放在共用入口，並分別以 `sh` 與 `bash` 執行全部案例；006 的 PowerShell 實作讀同一個檔案 |
| 5 | [constraint] Linux 腳本的副檔名用 .sh | 與原則 X 一致 | 離線檢查拒絕 `linux/` 下副檔名不是 `.sh` 的腳本 |
| 6 | [constraint] 維護工具只用 Python 標準函式庫 | 沒有牴觸 | `pyproject.toml` 沒有任何依賴；測試用 `unittest`（R12）。ShellCheck、shfmt、Podman 等是外部命令，不是 Python 函式庫 |
| 7 | [not-a-constraint] 下游 images 與 infra 的取用指令需要跟著改，在各自的 repo 進行 | 沒有牴觸 | 採納：本功能不改下游，只在 `contracts/access-cli.md` 提供它們要用的指令 |

## R1. 發佈與取用的位置

- **Decision**: 以 GitHub Release 發佈，tag 為 `vX.Y.Z`。Release 附兩個檔案：`run.sh`（入口）與 `SHA256SUMS`
  （該版全部可取用檔案的校驗碼）。其他腳本逐支從 `raw.githubusercontent.com` 的該 tag 取得，並比對 `SHA256SUMS`。
- **Rationale**:
  - 不需登入，也能只取單支（FR-001）。
  - 只有 tag、沒有 Release 的版本取不到 `SHA256SUMS`，所以未發佈的內容不會被取用（FR-002）；版本不存在時也在此失敗。
  - tag 被移動時校驗碼不符，會停止執行。
- **Alternatives considered**: 整包 tarball（不符合只取單支）；GitHub API（未登入有次數限制，且在 sh 解析 JSON 不可靠）；
  GitHub Pages（多一套部署）。

## R2. 共用入口的執行順序

- **Decision**: `linux/run.sh` 依序：解析參數、檢查平台與架構、補裝 bash、curl 與 CA 憑證、決定並印出版本、建立這趟的暫存目錄、
  取得 `SHA256SUMS` 與該版自己的 `run.sh`、把後續交給該版的 `run.sh`。
- **Rationale**:
  - 平台檢查排在補裝之前，才能在改動系統前拒絕（FR-025、US1-6）。
  - 一律交給該版的 `run.sh`，入口與腳本就來自同一個版本（SC-003）。
  - 實測：Alpine 3.25 容器與雲端映像都沒有 bash 與 curl，但 BusyBox `wget` 能下載 HTTPS 並跟隨 GitHub 的轉址。
  - 實測：Ubuntu 22.04、24.04、26.04 容器有 bash，沒有 curl 與 wget；沒有 `/etc/ssl/certs`，所以要一起裝 `ca-certificates`。
- **已知限制**: 較新的入口可能不接受舊的 Alpine。釘住版本時，入口也 MUST 從同一個版本取得。
- **Alternatives considered**: 每支腳本自帶取用邏輯（重複且會不一致）；只用 bash 入口（全新 Alpine 無法執行）。

## R3. 決定最新版本

- **Decision**: 用 curl 請求 `releases/latest`，從轉址後的網址取出 `vX.Y.Z`；取不出就失敗，不改用其他內容。
- **Rationale**: 實測有 Release 的 repo 會轉到 `releases/tag/<tag>`；沒有 Release 時轉到 `releases`，能明確判斷為失敗。
  這個網址不包含草稿與預先發佈版。
- **Alternatives considered**: 列出 git tag 排序（可能包含未發佈的版本，也需要 git）。

## R4. 版本規則與共用測試案例

- **Decision**: 規則寫在 [contracts/shared-cases.md](./contracts/shared-cases.md)，案例放在 `tests/cases/`，格式為 JSON。
  舊複本的處理（FR-007）也用同樣方式共用案例。
- **Rationale**: Python 標準函式庫與 PowerShell 5.1 的 `ConvertFrom-Json` 都能直接讀 JSON。Linux 端的版本規則只在入口實作一次。
- **Alternatives considered**: 在 Bash 再寫一份版本規則（同一平台有兩份實作，沒有好處）；YAML（兩邊都需要額外套件）。

## R5. 串接與單次決定版本

- **Decision**: 腳本以 `provision_run ubuntu/<名稱>.sh` 串接。它呼叫這趟的 `run.sh`，由暫存目錄內的紀錄得知版本，
  不再決定一次。串接路徑 MUST 是字面值。
- **Rationale**: 取檔、校驗與版本都只有一份實作；字面值路徑才能離線算出串接關係（FR-020）。
- **Alternatives considered**: 在檔頭另外宣告依賴（可能與實際呼叫不一致）。

## R6. 直接執行已下載的腳本

- **Decision**: 腳本載入 `lib/common.sh`。發現不是由入口啟動時，改由同一組腳本內的 `run.sh` 重新執行自己。
- **Rationale**: 平台檢查、版本輸出與錯誤處理都走同一條路徑，SC-002 在直接執行時也成立。
- **Alternatives considered**: 在 `lib/common.sh` 再寫一份平台檢查（會不一致）。

## R7. 下載整組

- **Decision**: `run.sh download <alpine|ubuntu>` 在目前目錄建立 `provision-<發行版>/`，內含 `run.sh`、`lib/`、該發行版的腳本、
  索引、`SHA256SUMS` 與 `VERSION`。先下載到同一目錄下的暫存資料夾並校驗，全部完成才替換。
- **Rationale**:
  - 放在專屬子目錄，才能判斷什麼是多出的檔案，不會誤判目前目錄的其他檔案。
  - 以舊複本自己的 `SHA256SUMS` 判斷修改，不需連網，也不需知道舊版本。
  - 先下載再替換，中途失敗時原內容不變。
- **細節**: 檔案缺少也視為修改過。目錄存在但沒有 `SHA256SUMS` 時，全部檔案視為多出。邏輯放在 Bash 的 `lib/download.sh`，入口只轉交。
- **Alternatives considered**: 直接散放在目前目錄（無法區分使用者自己的檔案）。

## R8. 容器層與映像來源

- **Decision**: 使用 Podman，映像取自 `public.ecr.aws/docker/library/`，以 digest 釘住；執行時加 `--cgroups=disabled`。
- **Rationale**:
  - 這是 spec 留給 plan 的決定。它是 Docker 官方映像的鏡射。實測 `alpine:3.25` 與三個 Ubuntu 版本都可匿名取得。
  - Docker Hub 對匿名下載有次數限制，反覆實測容易碰到。
  - 實測：在這台機器的非互動 session，Podman 預設設定因 systemd session 錯誤而無法啟動容器，加上該參數後正常。實測不需要資源限制。
- **Alternatives considered**: Docker Hub（四個 tag 都存在，但有次數限制）；`images` 產出的映像（spec 已排除）；
  Docker（需要常駐服務，維護者的機器也沒有安裝）。

## R9. 系統容器層

- **Decision**: 使用 Incus，映像取自 `images.linuxcontainers.org`。
- **Rationale**:
  - 實測：該來源有 Alpine 3.25 與三個 Ubuntu 版本；LXD 的 `images.lxd.canonical.com` 沒有 Alpine 3.25，無法滿足 FR-015。
  - Ubuntu 24.04 套件庫提供 Incus 6.0.0。
- **原則 IX 的例外**: 這個來源只保留最近的組建，無法長期釘住版本。列入 `docs/download-exceptions.md`；
  實測紀錄另外記下所用映像的 fingerprint。Incus 下載時會比對映像索引的雜湊（待確認）。
- **待確認**: 維護者的機器尚未安裝 Incus，這一層沒有實際執行過。
- **Alternatives considered**: LXD（缺 Alpine 3.25）；自行以 minirootfs 組出系統容器（多一份要維護的映像）。

## R10. VM 層

- **Decision**: QEMU 加 KVM，以官方雲端映像為唯讀底層、每支腳本一個全新的 overlay 磁碟；以 `cloud-localds` 產生 NoCloud 設定，
  以一次性 SSH 金鑰登入。預設時限 1800 秒，以 `--timeout` 覆寫。
- **Rationale**:
  - 實測：`alpine-3.25.1-x86_64-cloudinit-r0.qcow2` 校驗碼相符，以 KVM 與預設的 BIOS 開機，約 34 秒後可用 SSH 登入。
  - 實測：Alpine 映像的預設使用者 `alpine` 沒有 sudo，可免密碼使用 `doas`。Ubuntu 使用 `ubuntu` 與 sudo。
  - 以一般使用者登入再提權，之後 002 禁止 root 登入時仍可連線。
  - Ubuntu 取自 `cloud-images.ubuntu.com/releases/<代號>/release-<日期>/`，網址固定並有 `SHA256SUMS`。
- **待確認**: 三個 Ubuntu 雲端映像沒有實際開機；1800 秒是初始值，沒有量測依據。
- **Alternatives considered**: libvirt（多一層常駐服務）；`current` 網址（內容會變）。

## R11. 實測的判定

- **Decision**: 三層共用同一套判定，各層只實作建立環境、複製檔案、執行指令與清除。每支腳本在每個環境與系統版本都用全新的環境，
  順序是：執行、驗證、再執行、再驗證。驗證腳本輸出 `state: <名稱>=<值>`，兩次輸出 MUST 完全相同，且至少有一行。
- **Rationale**: 判定與環境分開，自我檢查才能不靠網路、容器或 VM 就測到真正的判定程式（FR-012）。比對實際狀態才能發現 US2-4。
- **送入目標環境的內容**: 以工作目錄組成與下載整組相同結構的腳本組，`VERSION` 為 `0.0.0-dev`，因此不需先發佈。
- **Alternatives considered**: 只看第二次的結束碼（看不出狀態改變）；同一環境測多支腳本（互相影響）。

## R12. 維護工具的測試

- **Decision**: `unittest`，指令為 `uv run python -m unittest discover -s tests -t .`。取用流程以標準函式庫的 HTTP 伺服器模擬 GitHub。
  需要 POSIX shell 的測試在 Windows 上標為 skip。
- **Rationale**: 遵守只用標準函式庫的限制；指令在 Windows 與 Linux 寫法相同。
- **Alternatives considered**: pytest（第三方套件，違反 constraint）。

## R13. 離線檢查的工具

- **Decision**: `bash -n` 與 `sh -n` 檢查語法，ShellCheck 檢查常見錯誤，`shfmt -i 2 -d` 檢查格式，其餘規則由 Python 檢查。
  固定使用 ShellCheck 0.11.0 與 shfmt 3.8.0，CI 下載相同版本並比對校驗碼。
- **Rationale**: 兩個版本是維護者機器上現有的版本（實測），本機與 CI 才會有相同結果。
- **待確認**: CI 要用的校驗碼在實作時量測並寫明（原則 IX）。
- **Alternatives considered**: 最新的 ShellCheck 0.12.0 與 shfmt 3.15.0（維護者要先升級，沒有必要的理由）。

## R14. 推送時自動檢查

- **Decision**: GitHub Actions 在每次 push、所有分支執行離線檢查、自我檢查與單元測試。第三方 action 以 commit SHA 釘住。
- **Rationale**: 滿足 FR-011。三項都不需容器或 VM；實測由維護者在本機執行（FR-013）。
- **Alternatives considered**: 只在 PR 執行（不符合每次推送）。

## R15. 內容指紋與受影響的腳本

- **Decision**: 每支腳本的指紋由它自己、它的驗證腳本、直接與間接串接的腳本、`run.sh` 與 `lib/common.sh` 計算。
  指紋與上一版不同就是受影響；腳本檔案本身不同才列為有改動。
- **Rationale**:
  - 紀錄綁定指紋，內容一改，舊紀錄自動失效（US3-3）。
  - 支援版本列在 `run.sh`，新增支援版本時全部腳本都要重測，符合原則 VII。
- **已知代價**: 修改入口或共用函式會要求重測全部腳本。
- **Alternatives considered**: 以 commit 判斷（與腳本無關的 commit 也會讓紀錄失效）；以時間判斷（不可靠）。

## R16. 實測紀錄的存放

- **Decision**: 存成 repo 內的 `records/` JSON 檔，每個腳本、環境與系統版本一個檔案，只保留最近一次結果。
- **Rationale**: 發佈依據可以公開查核，也能在另一台機器發佈。紀錄不在指紋範圍內，commit 紀錄不會讓它自己失效。
  repo 是公開的，所以 MUST NOT 記錄主機名稱、使用者名稱、路徑與腳本輸出。
- **Alternatives considered**: 只放本機（無法查核）；放在 Release 附件（發佈前還沒有 Release）。

## R17. 發佈步驟

- **Decision**: 維護者在本機執行 `release`。全部核對通過後以 `gh release create` 建立 tag 與 Release。
  工作目錄 MUST 乾淨，且 HEAD MUST 等於 `origin/main`。`--dry-run` 只核對並印出說明。
- **Rationale**: 核對的內容要與發佈的內容相同。上一版以 GitHub 的最新 Release 為準，與取用端一致。
- **0.x 與不相容**: 依 FR-023，0.x 期間標示不相容也不要求升主版號。
- **Alternatives considered**: 由 CI 在推送 tag 時發佈（tag 會先於核對存在）。

## R18. 索引與環境檢查

- **Decision**: 索引為每個發行版的 `index.tsv`，總清單為 `docs/scripts.md`，由檔頭宣告產生；離線檢查確認它們是最新的。
  環境檢查對必要命令執行版本查詢以確認種類；對實測工具只確認檔案是否存在。
- **Rationale**:
  - 005 的勾選安裝器在目標機器上以 Bash 讀索引，TSV 不需額外工具。
  - 實測：Ubuntu 24.04 的 `/usr/sbin/lxc` 是替身腳本，一執行就會嘗試安裝 LXD。所以不執行實測工具，以免違反 FR-009。
- **Alternatives considered**: JSON 索引（目標機器需要 jq）。

## R19. 示範腳本

- **Decision**: 兩個發行版各提供 `demo-base.sh` 與串接它的 `demo-chain.sh`，只在 `/var/lib/provision-demo/` 寫入檔案。
- **Rationale**: 本功能沒有真正的安裝腳本，US1 與 US3 的驗收需要一組可發佈、有串接關係且無害的腳本。
- **後續**: 002 交付真正的腳本後是否移除，由維護者決定。

## R20. 實作時的決定

實作階段依既有設計補上的細節，不改變 spec 與 contracts。

- **一趟的暫存目錄與下載的整組使用相同結構**：`run.sh`、`lib/`、`<發行版>/`、`VERSION`（第一行版本、第二行來源）、`SHA256SUMS`。
  環境變數 `PROVISION_RUN_DIR` 指向它；`run.sh` 所在目錄等於 `PROVISION_RUN_DIR` 時就是同一趟的後續步驟，不再決定版本，也不再印版本行。
  理由：串接、整組內執行與交給該版 `run.sh` 都走同一條路徑。
- **暫存目錄的 `SHA256SUMS` 路徑以 `linux/` 開頭，整組的沒有**。後續步驟缺少檔案時，以 `linux/<路徑>` 查校驗碼後下載；
  整組內查不到這種路徑，所以不會連網，直接回報沒有這支腳本。
- **內部命令 `run.sh --fetch <路徑>...`**：只在一趟之內可用，把檔案下載並校驗到 `PROVISION_RUN_DIR`，供 `lib/download.sh` 使用。
  理由：取檔與校驗只有一份實作（R5）。
- **版本行在取得該版 `SHA256SUMS` 之後才印**。理由：指定的版本是否存在此時才確定，不會印出不存在的版本。
- **整組內指定不同版本時以結束碼 2 停止**；補裝前置失敗（含不是 root）為 4。理由：contract 沒有指定，分別最接近用法錯誤與下載失敗。
- **整組的 `SHA256SUMS` 也列出 `VERSION`**，校驗碼在下載的機器上由寫入的內容算出。理由：`VERSION` 不是發佈檔案，但使用者修改它後
  重新下載同樣必須停止（FR-007、SC-006）；列入清單後，修改、缺少與覆蓋沿用同一套判斷，不需另外處理。
- **整組內執行 `download`** 沿用 `VERSION` 的版本與來源，內容仍從發佈版下載。
- **支援清單**在 `run.sh` 內是 `SUPPORTED_PLATFORMS="..."` 一行，供 `tools/scripts.py` 讀取。
- **容器映像以 `名稱@digest` 記錄，不帶 tag**。digest 與 VM 映像的校驗碼是 2026-12-29 向上游查得的值。

- **實測（2026-12-29，實作 VM 層與容器層時）**：四個系統版本的 VM 映像都能開機並登入，`demo-chain` 在每個版本約 25 秒內通過；
  容器層也實際執行通過。R10 對 Ubuntu 映像的待確認已解決，但 1800 秒是否足夠仍要等之後功能的真正腳本才能確認。
  Incus 層仍然沒有實際執行過。這些實測在暫存副本執行，沒有寫入 `records/`；正式紀錄由維護者產生。
- **收到 SIGTERM 時也清除環境**。理由：實測時發現以 `timeout` 終止工具會留下容器。
- **下載的 ShellCheck 0.11.0 沒有上游校驗碼**，`check.yml` 使用自行量測並寫明的值（原則 IX）；shfmt 的值與上游的 `sha256sums.txt` 相同。
- **上一版的查詢固定針對 `flysangel/provision`**，與入口的預設網址一致，不受 git remote 設定影響。GitHub 查詢成功且沒有任何
  已發佈的 Release 時才是第一次發佈；其他情況都視為無法得知。上一版的內容從 origin 的 tag 取得，不改動本機的 tag。
- **要發佈的 tag 已存在時拒絕**。理由：`gh` 會沿用既有的 tag，發佈的內容可能不是核對過的內容。

## 原標待確認的三項能力

FR-006、FR-008、FR-019 在舊專案沒有驗證依據。設計分別在 R7、R18 與 [contracts/tools-cli.md](./contracts/tools-cli.md)；
依 [quickstart.md](./quickstart.md) 驗證通過後才能當成事實。
