# Research: Windows 系統設定

**Date**: 2026-12-31 | **Spec**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md)

標「查證」的內容是 2026-12-31 讀取上游檔案、網頁或本 repo 得到的結果；標「實測」的內容在 Windows VM 確認過；標「待確認」的內容沒有依據。
本階段沒有 Windows 環境，也沒有安裝工具或下載映像，所以沒有任何 Windows 行為是實測過的。

## plan-input 逐項對照

執行 plan 前已逐項與 constitution v1.1.0、spec 及其他 [constraint] 項目比對。沒有不能同時成立的項目；第 8 項與 FR-004 需要特別的作法，見 R7。

| # | 項目 | 比對結果 | 如何遵守或考量 |
|---|---|---|---|
| 1 | [constraint] 版本規則與舊複本處理讀取 001 的兩個案例檔並通過全部案例，不複製、不略過 | 與 FR-001、FR-002 及 001 的 FR-005、FR-007 一致 | 測試直接讀 `tests/cases/` 的兩個檔案，逐案呼叫 PowerShell 5.1 的實作。Linux 沒有 PowerShell 5.1，由 GitHub 的 Windows 執行環境執行全部案例；在 Windows 上找不到 `powershell.exe` 是失敗，不是略過。發佈步驟核對該工作已通過（R13、R14） |
| 2 | [constraint] 維護工具只用 Python 標準函式庫 | 與原則 X 一致 | 序列埠通道用 `socket`，QMP 用 `json`，雜湊用 `hashlib`。QEMU、`genisoimage`、`swtpm` 是外部命令（R10） |
| 3 | [constraint] 目標機器只用內建的 Windows PowerShell 5.1 | 與原則 X 一致 | 腳本、驗證腳本、前置腳本與 VM 內的代理程式都是 PowerShell 5.1；送進 VM 的內容沒有 Python（R10） |
| 4 | [constraint] `.ps1` 一律 UTF-8 with BOM | 與 FR-018 的編碼檢查一致 | 離線檢查對 repo 內全部 `.ps1` 檢查 BOM 與 LF；`.gitattributes` 固定 `*.ps1 text eol=lf`，雜湊在兩種系統上才會相同（R12） |
| 5 | [constraint] 單支腳本不依賴同目錄的其他檔案；範本與設定內嵌 | 與 FR-001 一致 | 共用程式碼內嵌在每支腳本，由工具同步並檢查一致（R2）。TLS 的範本由上游程式內建，不需範本檔（R6） |
| 6 | [constraint] Linux 的紀錄格式與判定維持相容 | 與 FR-020 一致 | 不修改 `linux/`；紀錄的 `schema` 與欄位不變；Linux 的指紋算法不變。單元測試核對既有 Linux 紀錄仍有效（R13） |
| 7 | [constraint] 讀回的管道不可依賴被測的設定；OpenSSH 不能只靠 SSH | 與 FR-019 一致 | 以虛擬序列埠讀回，不使用網路、SSH、遠端桌面或 WinRM（R10） |
| 8 | [constraint] 任何腳本不等待按鍵或視窗，也不自行重開機 | 與 FR-001 一致；與 FR-004 的勾選選單可同時成立 | 選單腳本產生本機網頁、開啟後立即結束，勾選在瀏覽器進行（R7）。需要重開機時只在結尾說明；實測的重開機由維護者機器上的工具下令（R10）。離線檢查禁止相關指令（R12） |
| 9 | [constraint] 完成磁碟擴充與評估版登記並同意之後，才安裝 swtpm、FreeRDP 或下載映像 | 與 spec 的 Assumptions 一致 | 本階段都沒有安裝或下載。工具只接受維護者放好的 ISO，沒有下載功能（R11）。tasks MUST 把實機驗證排在管理者同意之後；repo 內目前沒有同意的紀錄。本功能不需要 FreeRDP |
| 10 | [not-a-constraint] 四個評估版 ISO 的版本與大小 | 與 FR-021 一致 | 採納為驗證映像，Windows 11 因此定為 24H2（R3）。本次讀取評估中心頁面得到 403，沒有重新查證 |
| 11 | [not-a-constraint] 估計需要 100 GB 以上；不足時一次只保留一個版本 | 沒有牴觸 | 採納。查證：目前可用 112 GB，但用量仍未量測；工具可逐一版本準備與刪除（R11） |
| 12 | [not-a-constraint] 評估期限、10 天內啟用、沒有校驗碼 | 與原則 IX 一致 | 採納。校驗碼由維護者量測後寫入 `tools/windows-platforms.json`，沒有值時拒絕使用；底層記錄建立日期，過期時拒絕（R11） |
| 13 | [not-a-constraint] 發佈工具要擴充 | 與 FR-020 一致 | 採納（R13） |
| 14 | [not-a-constraint] 舊的 infra 由 cloudbase-init 以 SYSTEM 取用單支腳本 | 與 FR-001 一致 | 採納。腳本 MUST 能以 SYSTEM 執行，所以只寫機器層級的設定（R5）；實測以 SYSTEM 執行。本功能只提供取用指令，不改 infra |
| 15 | [not-a-constraint] 舊專案的還原不能沿用 | 與 FR-016、FR-017 一致 | 採納。還原依原值記錄逐項設回（R4、R8、R9） |
| 16 | [not-a-constraint] Server 2025 的 SATA 與 e1000 不需另外的驅動程式 | 沒有牴觸 | 採納，四個版本使用相同的虛擬硬體；其他三個版本在建立底層時確認（R10） |
| 17 | [not-a-constraint] IIS Crypto CLI 的網址不含版本 | 與 FR-010、原則 IX 一致 | 採納。以校驗碼固定版本；不符就停止，也不改用其他來源（R6） |

## R1. 腳本的切分

- **Decision**: 七個設定項目各一支腳本，套用與還原在同一支：`7zip`、`system-tweaks`、`tls`、`ipv6`、`power`、`openssh`、`windows-update`。
  另有整批入口 `provision.ps1` 與選單 `menu.ps1`。
- **Rationale**: 一個項目對應一條設定需求（FR-007 到 FR-009、FR-011 到 FR-014）。FR-008 的五項在同一支，因為 spec 把其中的休眠稱為「該步驟」。
  套用與還原共用原值記錄的格式，放在一起才不會不一致。
- **整批的順序**: 上列順序就是套用順序，`openssh` 在 `windows-update` 之前（FR-006）；還原使用相反的順序。
- **Alternatives considered**: 套用與還原分成兩支（記錄的程式碼要維護兩份）；FR-008 拆成五支（實測次數增加，spec 沒有要求）。

## R2. 取用方式與內嵌的共用程式碼

- **Decision**:
  - 每支腳本都是 GitHub Release 的附件，單一檔案即可執行，參數是 `apply` 或 `restore`，以及可省略的 `-Version`。
  - 腳本決定版本後，取得該版的 `SHA256SUMS`。自己的內容與該版相同就繼續；不同就下載該版的同一支腳本，比對後改由它執行。
  - 共用程式碼的原稿是 `windows/lib/common.ps1`，由 `tools embed` 寫入每支腳本的固定區段；離線檢查確認逐位元組相同。
- **Rationale**:
  - 只取得一個檔案就能執行，且指定版本時內容一定來自該版（FR-001、US1-5 到 US1-7）。
  - 版本以已發佈的 Release 為準，最新版由 `releases/latest` 的轉址得知，與 Linux 相同（原則 V）。查證：該網址目前轉到 `releases/tag/v0.1.1`。
- **已知代價**: 修改共用程式碼會要求重測全部 Windows 腳本。
- **Alternatives considered**: 仿照 Linux 的共用入口 `run.ps1`（單支取用要兩個檔案，腳本也會依賴入口）；執行時下載函式檔（腳本依賴其他檔案）。

## R3. 支援的系統

- **Decision**: 依登錄檔 `CurrentBuildNumber`、`InstallationType` 與 `EditionID` 判斷，三者都符合才執行。清單見 [data-model.md](./data-model.md#支援的系統)。
  Windows 11 支援 24H2。處理器只支援 x64；32 位元的 PowerShell 拒絕執行。
- **Rationale**:
  - 驗證映像是 Windows 11 Enterprise 24H2，spec 要求依驗證映像寫明。Server 2025 與 Windows 11 24H2 的組建編號都是 26100，所以要看安裝類型。
  - 評估版的 `EditionID` 帶有 `Eval`，不接受它就無法用驗證映像實測。
- **注意（查證）**: 微軟對 Windows 11 24H2 Pro 的更新已經結束，Enterprise 與 Education 到 2027-10-12。改支援較新的版本要先更換驗證映像。
- **已知限制**: 每個版本以一種版次實測：Server 用 Standard 桌面體驗，用戶端用 Enterprise。Pro、Education 與 Datacenter 沒有逐一實測；
  spec 的 FR-019 以四個「版本」為驗證單位。Release 說明 MUST 寫明實測的版次。
- **實測（2026-12-31）**: 四個映像的組建編號、`EditionID` 與 `InstallationType` 都與 `tools/windows-platforms.json` 相符。
- **Alternatives considered**: 用 `Caption` 判斷（隨語言改變）；Windows 11 選 25H2 或 26H2（沒有查證過的評估映像）。

## R4. 原值記錄

- **Decision**: 原值存成 `%ProgramData%\provision\state\<項目>.json`；另在 `HKLM\SOFTWARE\provision\<項目>` 存狀態、記錄檔的 SHA-256，
  以及由本專案安裝的軟體。兩處都只允許 SYSTEM 與 Administrators 寫入。
- **寫入順序**: 先讀原值、寫暫存檔並改名，再把登錄狀態設為 `applying`，之後才改動系統，讀回確認後設為 `applied`。
- **Rationale**:
  - 改動前就有記錄，套用中途失敗也能還原；已有 `applying` 或 `applied` 時不重寫原值（FR-015）。
  - 兩處分開，才能區分「從未套用」與「套用過但記錄遺失」（FR-016）。
  - 由本專案安裝的軟體記在登錄，記錄檔遺失時仍能判斷可否移除。
- **FR-016 與 FR-017 的交界**: 記錄遺失且無法證明軟體由本專案安裝時，保留軟體，只把設定、服務與防火牆設為預設值並說明。
  理由：FR-017 禁止移除原有的軟體，誤刪比多留嚴重。
- **預設值的來源**: 每個版本的預設值在建立底層後由乾淨的 VM 讀出，內嵌在腳本。實測用「記錄遺失後還原」的案例，與同一台 VM 套用前的狀態比對。
  四個系統的預設值已於 2026-12-31 量測並內嵌。
- **Alternatives considered**: 只存一處（遺失後無法判斷是否套用過）；使用系統還原點（會影響其他設定，Server 也沒有）。

## R5. `system-tweaks`：檔案總管、休眠與 pagefile

- **Decision**: 只寫機器層級的設定，值見 [data-model.md](./data-model.md#設定項目的預期狀態)。使用者各自的設定屬於 007。
- **Rationale**:
  - 腳本以 SYSTEM 執行時，寫入目前使用者的設定只會影響 SYSTEM（plan-input 第 14 項）。
  - 查證（Policy CSP「Start」）：`HideRecentlyAddedApps` 與 `HideRecentJumplists` 都適用於裝置層級，Windows 10 1703 起支援。
  - pagefile 直接讀寫 `PagingFiles`，才能把多個磁碟或自動管理的原值完整設回。
  - 是否支援休眠以 Windows API `GetPwrCapabilities` 判斷；`powercfg` 的文字隨語言改變。
- **休眠的作法**: 只看 `GetPwrCapabilities` 的 `SystemS4`，不看 `HiberFilePresent`（關閉休眠後它也是 false）；是否支援記在原值，還原依記錄，不重新判斷。
  不支援時該步驟印出「略過」，其他步驟照常執行。實際使用中的 pagefile 只在套用並重開機後檢查，不列入還原前後的比對。
- **實測（2026-12-31，四個系統）**:
  - `NoRecentDocsHistory` 在微軟文件中只列為使用者層級，但寫在 HKLM 有效：套用並重開機後，在桌面開啟的文件不再出現在最近使用的文件。
  - 重開機後實際使用的 pagefile 是 128 MB；`HibernateEnabled` 是 0，沒有 `hiberfil.sys`。
  - 用戶端預設有 `hiberfil.sys`，但沒有 `HibernateEnabled` 這個值；休眠已開啟時再執行 `powercfg` 開啟不會寫入它，`no-hibernation` 案例因此先關再開。
- **待確認**: OneDrive 為使用者安裝時可能寫入該使用者自己的設定，蓋過機器層級的值；測試機沒有登入 OneDrive，無法確認。
  無效時記為限制，由 007 的登入設定處理。系統是否真的使用同一磁碟的第二個 pagefile 也沒有確認，案例只核對設定值。
- **Alternatives considered**: 以政策停用整個 OneDrive（超出「隱藏側邊欄」）；載入每個使用者的登錄檔（與 007 重疊）。

## R6. `tls`：IIS Crypto

- **Decision**: 下載 IIS Crypto CLI 4.0，比對 SHA-256 後執行 `/template best`，不使用 `/reboot`。之後讀回登錄值確認，不只看結束碼。
- **固定的值（查證，自行下載量測，上游沒有公布校驗碼）**:
  - 網址：`https://www.nartac.com/Downloads/IISCrypto/IISCryptoCli.exe`，會轉址到 `download.nartacsoftware.com`。
  - 大小 1,084,416 位元組；SHA-256 `013cc959714f52edd087ee8976abf2f645d354a8e76055b0040913a80889b39c`。
- **範本的內容（查證，由執行檔內讀出，沒有執行它）**: 範本日期 2025-01-15。停用 SSL 2.0、SSL 3.0、TLS 1.0、TLS 1.1，啟用 TLS 1.2；
  TLS 1.3 只在 Windows 2022 以上啟用；另設定加密套件順序與 DHE 最短 2048 位元。符合 FR-009。
- **原值的範圍（查證，由執行檔內的登錄項目表讀出）**: 五處登錄位置，見 [data-model.md](./data-model.md#設定項目的預期狀態)。
  還原時整個 `SCHANNEL` 子樹設回記錄的內容，套用時新增的鍵會移除。
- **是否已達成的判斷**: 各系統的確切套件清單還沒有量測，不能內嵌。執行範本前先移除 `Functions` 原則值，執行後把「IIS Crypto 的雜湊與 `Functions` 內容的雜湊」
  記在狀態登錄的 `Template`；相同才算達成。沒執行過、中途中斷、內容被改動或 IIS Crypto 換版時都會重新執行，第二次套用不會重新下載。
  執行時限 600 秒是沒有量測依據的初始值。
- **實測（2026-12-31，四個系統）**: 能以 SYSTEM 且無視窗執行；`Functions` 是字串（`REG_SZ`），TLS 1.2 的 `Enabled` 明確寫為 1，沒有 3DES。
  重開機後生效的套件在 Windows 11 與 Server 2025 都是 11 組。
- **Alternatives considered**: 自行寫入相同的登錄值（不符合 FR-010 指定的方式）；內嵌舊專案的範本檔（FR-009 指定使用內建範本）。

## R7. `menu.ps1`：勾選選單

- **Decision**: `menu.ps1` 先檢查系統與圖形介面，再產生一個本機網頁，用預設瀏覽器開啟後立即結束。
  網頁列出這個 Windows 版本可用的項目供勾選，並組出一行整批指令；使用者複製到系統管理員的 PowerShell 執行。
  指令固定使用選單這趟決定的版本，並以 `-Only` 帶入勾選的項目。
- **Rationale**: FR-004 要求勾選選單，plan-input 要求任何腳本都不等待視窗。內建的 `Out-GridView` 與視窗表單都會讓腳本停下來等待，
  不符合限制；改由瀏覽器處理勾選，兩者都能滿足。勾選後使用同一個整批入口，失敗處理與結果清單只有一份實作（FR-005）。
- **沒有圖形介面的判斷**: 工作階段編號是 0（服務、SYSTEM、SSH），或找不到該工作階段的 `explorer.exe`。此時說明原因、印出整批指令並以 1 結束。
- **已知代價**: 使用者多一次複製與貼上。若維護者願意放寬限制，讓選單例外地等待視窗，可以改用 `Out-GridView`；這要由維護者修改 plan-input。
- **實作時的決定**: 網頁檔放在使用者的暫存目錄，不自動刪除（瀏覽器在腳本結束後才讀取），畫面與輸出都說明可以刪除；網頁也可選擇還原。
  沒有圖形介面時，整批指令印到 stdout、原因寫到 stderr。
- **安全**: 網頁不連網、不執行指令；項目來自比對過校驗碼的 `menu.json`，文字在輸出前跳脫。
- **Alternatives considered**: 網頁直接啟動腳本（需要註冊自訂網址或開本機服務，也要等待）；GitHub Pages（不知道使用者的 Windows 版本，也多一套部署）。

## R8. `7zip`、`ipv6`、`power` 與 `windows-update`

- **7-Zip**:
  - **Decision**: 固定 26.07 的 x64 MSI，以 `msiexec /qn /norestart` 安裝。
    網址 `https://github.com/ip7z/7zip/releases/download/26.07/7z2607-x64.msi`；
    SHA-256 `0b3eed0aafd44d1a22052d84f487ab563fc05ba46260c3181436f2b9f4c3b82b`（查證：自行下載量測，與 GitHub 顯示的值相同）。
  - 以登錄狀態記下的產品代碼判斷是否由本專案安裝。換版時先下載並比對新版，再移除舊版、安裝新版，下載失敗時舊版不受影響。
  - 還原時若目前的版本不是本專案裝的那一個，保留它並說明（FR-017）。
  - 產品代碼 `{23170F69-40C1-2702-2607-000001000000}`（查證：由 MSI 內的字串讀出）。
  - 有別的來源時（包含本專案安裝後使用者另外安裝，或只有 `7z.exe` 而沒有安裝紀錄），套用略過，還原全部保留並說明；兩者可能共用同一個目錄，不移除其中一個。
  - 7-Zip 不是 Windows 內建，所以記錄遺失時的預設值是「未安裝」，不需要量測；只移除登錄記下的產品代碼。
  - 實測案例的舊版：25.01 x64 MSI，網址 `https://github.com/ip7z/7zip/releases/download/25.01/7z2501-x64.msi`，
    SHA-256 `e7eb0b7ed5efa4e087b7b17f191797f7af5b7f442d1290c66f3a21777005ef57`（查證：2026-12-31 自行下載量測，與 GitHub 顯示的值相同）。
  - **Alternatives**: EXE 安裝檔（移除時沒有產品代碼可核對）；winget（Server 2022 不一定有）。
- **IPv6**:
  - **Decision**: 以 `Disable-NetAdapterBinding` 停用 `ms_tcpip6`，用網卡的 GUID 記錄原本是否啟用。還原只啟用原本啟用的網卡；已不存在的網卡列出並略過。
  - 只處理看得到且有 `ms_tcpip6` 繫結的網卡，不含隱藏介面（WAN Miniport 之類的系統元件）。原本停用、套用後被人啟用的網卡，還原時設回停用（FR-016）。
  - **實測（2026-12-31）**: 四個系統的案例都通過。停用裝置後 `Get-NetAdapter` 仍會列出它（Server 2025），所以 `adapter-changes` 改用 `pnputil`
    移除與重新掃描。實測的 VM MUST 有兩張網卡。
  - **Alternatives**: `DisabledComponents` 登錄值（影響之後新增的介面，不符合 FR-011）。
- **電源**:
  - **Decision**: 啟用平衡計劃並設定六個逾時值（顯示、睡眠、休眠，各有插電與電池）。原值是原本啟用的計劃與平衡計劃的六個值。
    數值取 `powercfg /query` 輸出的十六進位數字，不依賴語言。不重置、不刪除任何計劃。
  - 讀取改用 `powercfg /qh`，目的是連隱藏的設定一起列出；同一設定的輸出取最後兩個十六進位數字（插電、電池），數量不符就失敗。
  - 平衡計劃不存在時停止並回報失敗。
  - **實測（2026-12-31，四個系統）**: `/qh` 的輸出符合這個格式；整批套用時 `system-tweaks` 先關閉休眠，之後仍能讀取與設定休眠逾時。
- **自動更新**:
  - **Decision**: 刪除 `WUServer`、`WUStatusServer`、`UpdateServiceUrlAlternate`、`UseWUServer`，並設定 `NoAutoUpdate` 為 1。
    原值包含每個值是否存在、型別與內容。驗證只看政策值（FR-014）。
  - 查證：微軟文件寫明 `NoAutoUpdate` 為 1 表示停用自動更新，位置是 `HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU`。
  - **實測（2026-12-31）**: 兩個 Server 原本就有 `AU` 機碼（內有 `AUOptions`=3），用戶端沒有。五個值在四個系統都不存在，記錄遺失後的還原與套用前相同。
  - **已知限制**: 網域的群組原則可能重新寫入這些值，本功能不處理。

## R9. `openssh`

- **Decision**:
  - 以 `Add-WindowsCapability` 安裝缺少的 Client 與 Server，把 `sshd` 設為自動啟動並啟動，另建自己的防火牆規則 `provision-openssh-22`（所有設定檔、TCP 22）。
    既有的 `OpenSSH-Server-In-TCP` 規則不修改。
  - 還原時移除自己的規則、設回 `sshd` 的啟動類型與執行狀態，只移除登錄記為由本專案安裝的能力。
  - 還原一律交給一次性的 SYSTEM 排程工作執行，前景只轉印結果。工作不隨連線中斷而停止，完成後刪除自己，結果寫在狀態目錄。
- **Rationale**:
  - 查證：Server 2025 內建 OpenSSH；其他版本要另外安裝，安裝時會建立 `OpenSSH-Server-In-TCP`。
  - 用自己的規則，還原時不必猜測原有規則的內容。
  - 移除或停止 `sshd` 會中斷目前的連線；一律用排程工作，只有一條路徑要驗證。
- **實作時的決定**:
  - 排程工作 `provision-openssh-restore` 沒有觸發程序，依序執行「還原」與「清理」兩個動作；清理會刪除目錄並註銷工作，前景中斷時也會執行。
    前景最多等 45 分鐘、工作時限 60 分鐘，兩者都是沒有量測依據的初始值。
  - 原本就有同名規則時，只在它與本專案的規則只差「是否啟用」與「設定檔」時接手；其他內容不同就在改動前拒絕，因為無法完整設回。
  - 套用後狀態是 `InstallPending` 時回報失敗並說明要重開機後再套用；還原後的 `UninstallPending` 與 `Staged` 視為已移除並說明。
  - `ssh` 案例的 `sshd` 原本就在執行，還原不會中斷連線；中斷的情形由 `disconnected` 案例以強制結束前景行程代替，沒有真的經過 SSH。
  - `wsus` 案例排除 Server 2025：它內建 OpenSSH，先移除可能要重開機，而 `script` 流程不能重開機。
- **WSUS**: 安裝失敗且有設定 `UseWUServer` 時，說明機器指向 WSUS、可能沒有提供 OpenSSH。不繞過 WSUS。
- **保留的檔案**: `%ProgramData%\ssh` 內可能有使用者放入的金鑰，還原不刪除並在結尾說明。
- **實測（2026-12-31）**: 全部案例在四個系統通過。
  - 還原工作能由自己的動作註銷；從唯讀來源（例如光碟）執行時，要先清除複本的唯讀屬性，否則第二次還原會失敗。
  - 四個系統都預先安裝 Client，只有 Server 2025 預先安裝 Server；評估版能由 Windows Update 取得。
  - Windows 11 指向連不上的 WSUS 時安裝失敗並說明原因，沒有改由 Windows Update 取得。
  - Windows 11 24H2 安裝 Server 每次約 15 分鐘，同時會下載累積更新；暫停自動更新也一樣。
- **Alternatives considered**: GitHub 上的 Win32-OpenSSH（多一個要維護的來源）；只在偵測到 SSH 時用排程工作（要驗證兩條路徑）。

## R10. 實機驗證的環境與讀回管道

- **Decision**: QEMU 加 KVM，四個版本使用相同的 q35、SATA 磁碟與 e1000 網卡。每個案例使用全新的 overlay。
  - **讀回與下令**: 虛擬序列埠。VM 內有一個開機時以 SYSTEM 啟動的 PowerShell 代理程式，讀取 COM1 的命令並回傳結束碼與輸出。
  - **送入檔案**: 以 `genisoimage` 產生的唯讀光碟，內含整組腳本、驗證腳本與前置腳本。
  - **重開機**: 由維護者機器上的工具經序列埠下 `shutdown /r /t 0`，以開機時間改變且代理程式回應確認。
  - **連線 22 埠**: 由維護者的機器經 QEMU 轉送的埠連線，以一次性金鑰登入並執行一個指令（FR-012）。
- **Rationale**:
  - 序列埠不依賴七個設定中的任何一個，並使用 Windows 內建的驅動程式。
  - 完整重開機才會套用 pagefile；用戶端的 ACPI 關機可能是快速啟動，不能取代重開機。
- **韌體**: Windows 11 使用帶 Secure Boot 的 OVMF 與 `swtpm`；其他三個使用傳統 BIOS，舊專案已用它裝過 Server 2025。
  查證：OVMF 已在機器上，`swtpm` 還沒有安裝。
- **實作時的決定**:
  - 協定的每個訊框是一行 ASCII（編號、長度、SHA-256、base64）；損毀就以相同編號重送，執行分成啟動、查詢、讀取三步，重送不會執行第二次。
  - 開機期間維護者的機器只聽不送，等代理程式先出聲，避免 Windows 把序列資料當成滑鼠。
  - 重開機以揮發性的登錄值判斷，不受時鐘調整影響。每個 VM 有兩張網卡，第二張不能連外，供 `ipv6` 的案例使用。
  - 桌面案例使用自動登入的管理員。用戶端的內建 Administrator 維持停用，另建 `provision`；Server 使用 Administrator。密碼每個底層隨機產生。
  - 狀態 A 與狀態 C 在前置或改變腳本之後直接讀回，不重開機；沒有套用時的還原也不重開機。
- **實測（2026-12-31）**: 四個系統都能無人安裝、自動登入並執行代理程式，也都能辨識磁碟與網卡；沒有預先設定的 `swtpm` 能通過 Windows 11 的安裝檢查。
  用戶端的 VM 支援休眠，Server 預設沒有休眠檔。代理程式偶爾在檔案改名的瞬間讀取失敗，主機端會重試查詢（最多 5 次）。
- **Alternatives considered**: SSH（被 `openssh` 影響）；WinRM（依賴網路與防火牆，標準函式庫也沒有用戶端）；QEMU guest agent（要另外安裝驅動程式與程式）；
  離線讀取磁碟（看不到執行中的服務與網路）。

## R11. 映像與底層

- **Decision**: 維護者自行登記並下載 ISO。`tools windows-image` 有兩個動作：`measure` 印出 ISO 的大小與 SHA-256；`build` 比對
  `tools/windows-platforms.json` 的值後無人安裝，產生唯讀底層並寫下建立日期。工具沒有下載 ISO 的功能。
- **Rationale**:
  - 下載需要登記與同意條款，由人處理；工具沒有下載功能，就不會在同意之前下載。
  - `sha256` 初始為空值，為空時 `build` 拒絕執行，不會使用沒有量測過的映像。
- **期限**: 底層超過該版本的評估天數時拒絕使用，要重新建立。Server 建立時 MUST 連網完成啟用；無法確認啟用時 `build` 失敗。
  Windows 10 的評估天數沒有查證，`tools/windows-platforms.json` 暫用與 Windows 11 相同的 90 天（待確認）。
- **帳號**: 無人安裝的管理員密碼每次隨機產生，只存在維護者快取目錄、權限 0600 的檔案，不寫入 repo、紀錄或輸出。
- **實作時的決定**:
  - 底層在同一個快取目錄的暫存目錄建立，全部確認後才改名；失敗或中斷時刪除。已有底層時 `build` 拒絕執行，要先 `remove`。
  - 安裝後不接光碟再開機一次才確認系統與啟用狀態，與實測的開機方式相同。用戶端也嘗試啟用，但沒有啟用時只顯示，不算失敗。
  - 建立前要求 40 GiB 的可用空間，總時限 4 小時；兩者都是初始值，沒有量測過。
- **量測（2026-12-31）**: 四個 en-US ISO 由微軟的下載主機取得，大小與 SHA-256 已寫入 `tools/windows-platforms.json`。應答檔的映像名稱
  比對 `install.wim` 的 `NAME`：Server 是 `Windows Server <年份> SERVERSTANDARD`，「… (Desktop Experience)」是 `DISPLAYNAME`，不能用。
- **實測（2026-12-31）**: 管理者已同意四個版本的評估版條款。安裝 7 到 27 分鐘，每個底層佔用 9 到 14 GiB；四個都在建立時完成啟用。
  評估中心的 Windows 11 頁面已換成 26H2，Windows 10 的頁面已轉走，之後可能無法再取得相同的映像。
- **待確認**: Windows 10 評估版的期限。
- **Alternatives considered**: 工具自動下載（違反 plan-input 第 9 項的順序）；每次實測都重新安裝（時間過長）。

## R12. 離線檢查

- **Decision**: `tools check` 增加 Windows 的規則，不需要 Windows 就能執行；規則見 [contracts/tools-cli.md](./contracts/tools-cli.md#check)。
  語法由新的 `tools windows-syntax` 以 PowerShell 5.1 的剖析器檢查，只能在 Windows 執行；在其他系統上執行是失敗。
- **推送時**: `check.yml` 增加 `windows` 工作，在 GitHub 的 Windows 執行環境（固定為 `windows-2025`）跑 `windows-syntax` 與 `plan.md` 的測試指令。
- **Rationale**: 對應 FR-018 的四項要求。結構與語法分開，維護者在 Linux 仍能檢查大部分內容。
- **測試的分工**: 需要 PowerShell 5.1 的單元測試在 Linux 標為 skip，在 Windows 一定執行。其他測試若在 Windows 失敗，要修正或標明原因，不從指令排除。
- **FR-018 的驗證結果**（2026-12-31，在 Linux 執行）: 正確的 repo 沒有問題；下列違規案例都被回報，並指出檔案或項目。
  案例在 `tests/test_windows_check.py`，另由 `tests/test_check.py` 確認已接到 `tools check`。

  | 規則 | 已驗證會被回報的違規 |
  |---|---|
  | `windows-items` | 旗標、選單、腳本、驗證腳本、案例檔各缺一項；項目只出現在旗標；入口出現在旗標或選單；旗標不是 `true`；檔案損壞；`openssh` 排在 `windows-update` 之後 |
  | `windows-encoding` | 沒有 BOM、多個 BOM、不是 UTF-8、含 CR |
  | `windows-header`、`windows-common` | 缺少嚴格模式；共用區段不同、缺少，或原稿不正確 |
  | `windows-forbidden` | 等待輸入、開啟視窗、重開機的寫法；檔名或內容含 `RDPMultiSession` |
  | `windows-platforms`、`binary`、`cases` | 兩份支援清單不同；執行檔的副檔名與開頭；案例檔的問題 |

  所以在這個 repo，離線結構檢查可以當成事實。它不檢查 PowerShell 語法，也不證明設定有效；spec 的標記由維護者決定是否更新。
- **`docs/scripts.md`**: Windows 的資料有問題而算不出清單時，不回報 `index`，由其他規則回報原因，避免同一件事出現兩次。
- **實測（2026-12-31）**: `windows-syntax` 與單元測試在 GitHub 的 `windows-2025` 執行環境通過。
- **Alternatives considered**: 在 Linux 安裝 PowerShell 7 檢查語法（版本不同，FR-018 指定 5.1）；PSScriptAnalyzer（spec 沒有要求，且是第三方模組）。

## R13. 指紋、紀錄與實測判定

- **Decision**: Windows 的程式另放模組，與 Linux 共用 `records.py` 的格式。紀錄在 `records/windows/<名稱>/vm--<系統版本>.json`，
  `script` 為 `windows/<名稱>.ps1`，`environment` 為 `vm`，`schema` 仍為 1。
- **指紋**: 腳本、驗證腳本、案例檔與案例的腳本；`provision.ps1` 另含全部項目、`flags.json` 與 `menu.json`，因為它會執行它們。
  `menu.ps1` 另含 `menu.json` 與 `provision.ps1` 的指紋來源。支援清單在共用區段內，修改後全部重測，符合原則 VII。
- **判定**: 順序與規則見 [contracts/test-cases.md](./contracts/test-cases.md)。還原後的狀態與套用前逐行比對。
- **命令**: 使用獨立的 `tools test windows-vm`。理由：既有的 `test vm` 範圍與結果不變，沒有 Windows 映像的維護者不受影響。`verify` 在最後加上這一步。
- **自我檢查**: 以假的工作階段加入「正確」「還原不完整」「第二次套用後改變」「從未套用卻沒有略過」四個案例，不需要 VM。
- **Alternatives considered**: 修改 `judge.py` 同時支援兩者（流程不同，會增加 Linux 判定改變的風險）；提高 `schema`（會讓 Linux 紀錄失效）。

## R14. 發佈

- **Decision**:
  - `SHA256SUMS` 加入 `windows/` 的檔案；Release 附件加入 `windows/` 的全部 `.ps1`（驗證腳本除外）。
  - 發佈前以 GitHub 的 check runs 確認該 commit 的 `check` 與 `windows` 兩個工作都由 GitHub Actions 完成且成功。沒有、執行中或失敗都拒絕，所有發佈都適用。
  - 說明加入支援的 Windows 版本與實測的版次。
- **Rationale**: FR-018、FR-020 與原則 VI。發佈要求 HEAD 等於 `origin/main`，而每次推送都會執行該工作，所以一定查得到。
- **同名的 check run**: 同一個 commit 有多筆時全部都要成功，避免只看到其中一次的結果；代價是任何一筆失敗都要重跑。
- **相容**: 查證：`linux/run.sh` 與 `lib/download.sh` 只讀清單中 `linux/` 開頭的行，加入 `windows/` 不影響它們。
- **待確認**: 第一次含 Windows 的發佈前，用 `--dry-run` 確認 check runs 的回應格式。查證：`check` 工作由 `github-actions` 回報。

## R15. 下載整包

- **Decision**: `provision.ps1 download` 在目前目錄建立 `provision-windows/`，內容是 `windows/` 的發佈檔案、`SHA256SUMS` 與 `VERSION`。
  舊複本的規則、暫存後替換與結束碼與 Linux 相同。
- **旗標**: `flags.json`。使用者修改旗標後會視為有修改，再次下載時停止並列出，這正是 US3-9 要求的行為。不想改檔案時可用 `-Only`。
- **直接執行單支 `provision.ps1`**: 沒有整包時，只把該版的 `flags.json`、`menu.json` 與要執行的項目腳本取到暫存目錄再執行，結束後刪除。
- **在整包內執行 `download`**: 沒有 `-Version` 時沿用該包的版本，與 Linux 相同；要換成最新版時在整包外執行。
- **Rationale**: 只用 JSON，PowerShell 5.1 與 Python 標準函式庫都能直接讀取。
- **Alternatives considered**: 壓縮檔（要另外產生附件與校驗）；`.psd1`（Python 無法直接讀）。

## 實機確認的結果

2026-12-31 在四個系統的評估版完成：無人安裝、代理程式、九支腳本的全部案例（36 份通過紀錄），以及下列人工項目。

- **選單**：在四個系統的桌面開啟選單，勾選 `power` 與 `windows-update` 並按複製，執行剪貼簿的指令後只套用這兩項。
  第一次使用 Edge 時會先出現它的首次設定畫面，完成後才看得到選單。
- **桌面**：套用並重開機後開啟的文件不再出現在最近使用的文件。
- **CI**：`windows` 工作執行語法檢查與需要 PowerShell 5.1 的單元測試；放入語法錯誤時會失敗，並指出檔案與行號。
- **時限與空間**：安裝不到 30 分鐘、底層不超過 14 GiB，現有的 4 小時與 40 GiB 足夠；最久的案例約 40 分鐘，7200 秒足夠。

仍沒有確認的事：

- 已登入 OneDrive 的使用者，側邊欄是否隱藏（R5）。
- Windows 10 評估版的期限（R11），以及發佈時 check runs 的回應格式（R14）。
- 有程式不肯結束時，沒有 `/f` 的 `shutdown /r` 會不會等不到重開機；實測中沒有遇到。
