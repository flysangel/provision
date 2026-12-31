# Research: Windows 帳號、遠端桌面與登入設定

**Date**: 2026-12-31 | **Spec**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md)

標「查證」的內容是 2026-12-31 讀取上游檔案、微軟文件、本 repo 或維護者的機器得到的結果；標「待實測」的內容沒有在 Windows 上確認過，MUST NOT 當成事實。
plan 階段沒有啟動任何 Windows VM。標「實測」的內容是實作時（2026-12-31）在四個底層的 VM 以探測腳本得到的結果，寫回本文件；探測腳本不在 repo 內。

## plan-input 逐項對照

執行 plan 前已逐項與 constitution v1.1.0、spec 及其他 [constraint] 項目比對，沒有互相衝突的項目。

| # | 項目 | 比對結果 | 如何遵守或考量 |
|---|---|---|---|
| 1 | [constraint] 密碼以環境變數帶入，不接受命令列參數，也不寫入清單、記錄檔或原值記錄 | 與原則 III、FR-001、FR-003 一致 | 只讀 `PROVISION_<帳號>_PASSWORD`；`param` 固定為動作與版本。清單出現密碼欄位就停止，訊息不印出值。原值記錄與登錄只有 SID 與密碼的變更時間（R3、R4） |
| 2 | [constraint] 判斷預設密碼時不可反覆嘗試登入 | 與 FR-003 可同時成立 | 主要比對密碼的變更時間，不登入。只有時間不明時才驗證一次，結果依變更時間記下，同一個密碼不會有第二次；鎖定門檻低於 5 時不驗證（R4） |
| 3 | [constraint] 沿用 006 的 VM 流程；維護工具只用標準函式庫 | 與原則 X、FR-017 一致 | 沿用底層、overlay、序列埠讀回與紀錄格式，只增加 `steps` 流程與 3389 的轉送。FreeRDP、Xvfb 是外部命令（R11） |
| 4 | [constraint] `.ps1` 是 UTF-8 with BOM；附帶內容內嵌 | 與 006 的 FR-018 一致 | 新的 `.ps1` 都受既有檢查。提醒與登入設定的小程式是腳本內的字串，寫到目標機器時也帶 BOM（R4、R6） |
| 5 | [constraint] 目標機器只用內建的 Windows PowerShell 5.1 | 與原則 X 一致 | 讀取工作階段與記憶體使用內建的 `Add-Type`，不安裝任何模組 |
| 6 | [constraint] TermWrap 由本專案的腳本安裝與還原 | 與 FR-009、FR-010 一致 | 只下載 v0.7 的 zip，取出兩個 DLL。不使用上游的 `SetupMenu.cmd`、`.reg` 或更新功能（R8） |
| 7 | [constraint] 不自行重開機 | 與原則 VIII、FR-018 一致 | 只有 `rds-host` 需要重開機，在結尾說明；`Install-WindowsFeature` 不使用自動重新啟動的參數。實測的重開機由維護者機器上的工具下令（R9） |
| 8 | [constraint] 工作階段主機的角色由 Windows 內建功能安裝 | 與 FR-018 一致 | 以 `Install-WindowsFeature RDS-RD-Server` 安裝；讀回角色狀態才算成功，只有機碼不算（R9） |
| 9 | [not-a-constraint] TermWrap 上游與 v0.7 | 與 FR-010 一致 | 採納 v0.7。查證：它仍是最新發佈版，之後的原始碼有事件記錄等改進，但沒有發佈，所以不使用 |
| 10 | [not-a-constraint] zip 的 SHA-256 沒有自行核對 | 與原則 IX 一致 | 採納。查證：已自行下載，482,835 位元組，SHA-256 與所列相同 |
| 11 | [not-a-constraint] v0.7 需要 Visual C++ v14，並要重開機 | 與原則 II 有關，要更正 | 不採納前半：查證 v0.7 的 x64 `TermWrap.dll` 與 `Zydis.dll` 只匯入系統內建的 `msvcrt.dll`，v0.6 的發佈說明也寫已改連結它。實測只重新啟動服務就足夠（R8） |
| 12 | [not-a-constraint] 25H2 最多同時 3 人的回報 | 沒有牴觸 | 不處理。支援的是 24H2，FR-017 只要求兩個帳號；使用說明只宣稱實測過的人數 |
| 13 | [not-a-constraint] Defender 可能攔截 | 與 FR-012 一致 | 採納。安裝時確認檔案仍在且雜湊相符，被移除就還原；不更動防毒設定。實測在乾淨的 VM 沒有被攔截，條件見 R8 |
| 14 | [not-a-constraint] TermServ-Manager 可供參考 | 與第 6 項一致 | 不採用它的程式，原因是專案很新，也違反第 6 項。只沿用「替換 ServiceDll、重新啟動服務、失敗就設回」這個一般做法 |
| 15 | [not-a-constraint] 授權政策機碼與 LicensingMode 的值 | 與 FR-019 一致 | 採納（R9） |
| 16 | [not-a-constraint] 沒有網域時用每裝置 CAL；CAL 的版本限制 | 與 FR-020、Edge Cases 一致 | 採納，寫入使用說明；沒有網域卻指定每使用者時只警告，仍依指定設定（查證：微軟文件兩點都有寫） |
| 17 | [not-a-constraint] 不裝 Connection Broker 的文章只列到 2019 | 與 FR-018 一致 | 採納。實測：2022 與 2025 都以三個帳號同時連線確認（R9）。查證：文章內文列 2012 R2、2016、2019，但標示適用於「支援中的 Windows Server」 |
| 18 | [not-a-constraint] 預設密碼的組成與 bigred 的全名 | 與 FR-003 一致 | 採納。查證：`Provision-2026` 是 14 個字元；微軟文件寫複雜性規則會拆解全名逐段比對。`bigred` 不設定全名（R3） |
| 19 | [not-a-constraint] 遠端桌面的驗證需要 FreeRDP，管理者同意後安裝 | 與 FR-017 一致 | 採納。查證：維護者的機器已有 005 使用的 `xfreerdp3`（3.33.1）與 `Xvfb`，不需要再安裝 |
| 20 | [not-a-constraint] 實測案例不支援遠端桌面 | 與 FR-017 一致 | 採納，擴充 Windows 的案例流程（R11）。005 已有 Linux 的遠端桌面登入，只重用啟動用戶端與虛擬畫面的部分 |
| 21 | [not-a-constraint] 舊帳號不能自行更改密碼 | 與 FR-003 一致 | 採納，建立的帳號可以自行更改密碼 |
| 22 | [not-a-constraint] 舊登入設定每次強制覆寫 | 與 FR-008 一致 | 採納，改用每個使用者只執行一次的 Active Setup（R6） |
| 23 | [not-a-constraint] 縮圖設定在 Windows 11 是否有效 | 與 FR-007 有關 | 採納。實測：四個系統都有效（R6） |

## R1. 腳本的切分與名稱

- **Decision**: 五個設定項目與一個檢查入口。依套用順序是 `logon-settings`、`accounts`、`hide-shutdown`、`termwrap`、`rds-host`，接在 006 的七項之後；
  狀態檢查是 `remote-desktop-status.ps1`，與 `provision`、`menu` 一樣是入口，不是設定項目。
- **Rationale**:
  - 每項可單獨執行、還原與實測；TermWrap 與工作階段主機的適用系統、前置與風險都不同，不放在一起。
  - 狀態檢查不改動系統，不符合「套用、還原」的固定參數與原值記錄流程。
- **Alternatives considered**: 在 `termwrap` 與 `rds-host` 加入 `status` 動作（要修改全部項目共用的 `param` 與流程，並重測 006 的項目）。

## R2. 共用程式碼

- **Decision**: 不修改 `windows/lib/common.ps1`。遠端桌面共用的部分另放 `windows/lib/remote-desktop.ps1`，由 `tools embed` 寫入
  `accounts`、`termwrap`、`rds-host`、`remote-desktop-status` 的第二個固定區段 `# provision:remote-desktop`，離線檢查確認相同。
- **內容**: 開啟遠端桌面與防火牆規則、讀取 TermWrap 與工作階段主機的狀態、固定的檔案雜湊。
- **Rationale**: 006 的七個項目內容不變，28 份紀錄仍有效；`provision` 與 `menu` 因為內容改變而重測。四支腳本使用同一份程式，結果才會一致。
- **Alternatives considered**: 放進 `common.ps1`（七個無關的項目都要重測）；各自複製（沒有工具確認一致）。

## R3. `accounts`：清單、群組與還原

- **清單的帶入**: `PROVISION_ACCOUNTS` 是 JSON 陣列，格式見 [data-model.md](./data-model.md#帳號清單)。沒有設定時只有 `bigred`，群組是 Administrators；
  設定後只依清單建立。空字串視為沒有設定，空陣列是錯誤。
  - 理由：無人值守的呼叫端不必先放檔案；整批執行時環境變數會自然傳給項目。
- **密碼的帶入**: `PROVISION_<帳號>_PASSWORD`，例如 `PROVISION_BIGRED_PASSWORD`，與 002 相同。Windows 的環境變數與帳號名稱都不分大小寫。
  - 變數存在但為空字串是錯誤。查到不屬於清單中任何帳號的 `PROVISION_*_PASSWORD` 也是錯誤：多半是拼錯，忽略會靜靜改用公開預設密碼。
- **改動前的檢查**: 格式、重複、帳號名稱、群組是否存在、密碼規則中能事先判斷的部分（長度、種類、是否含帳號名稱），全部通過才開始。
  群組可用名稱或 SID；內建群組的名稱會隨語言改變，所以文件建議用 SID。
- **建立**: 以 `New-LocalUser` 建立，不設定全名，密碼不會到期，使用者可自行更改。加入指定的群組與 Remote Desktop Users（`S-1-5-32-555`）。
  建立之後的步驟失敗時，刪除這次剛建立的那個帳號再回報失敗。
  - 密碼不會到期的理由：Windows 預設 42 天到期，到期後遠端桌面無法登入更改（待實測），無人看管的機器會失去管理帳號；提醒更改由 R4 負責。
  - 密碼複雜性規則由 `secedit.exe /export` 的 `PasswordComplexity` 判斷（內容不隨語言改變），長度與鎖定門檻由 `NetUserModalsGet` 判斷。
    複雜性規則沒有啟用時不檢查種類與帳號名稱。四個底層的值見「實測：原始值」。
- **帶入密碼**: 每次都重設，結果是「成功」而不是「略過」。理由：要知道目前的密碼是否相同就要嘗試登入，或留下密碼的雜湊，兩者都不允許（R4、第 1 項）。
- **已存在的帳號**: 只補上缺少的群組，帶入密碼時才重設。停用的帳號不自動啟用，回報失敗，因為無法登入。
- **還原的依據**: 以狀態登錄的 `Installed` 記下由本專案建立的帳號 SID，以及替既有帳號加入的群組。還原只刪除這些帳號、移除這些群組。
  - 理由：第二次套用可以換清單，而原值記錄不能重寫（006 的 FR-015）；記錄遺失時也仍能正確還原，不會誤刪。用 SID 才不會刪到同名的新帳號。
- **還原前的停止條件**（在任何改動前檢查）:
  - 要刪除的帳號是目前執行的帳號，或它的使用者設定檔正在載入（含中斷連線的工作階段與 SSH）。偏向停止，不會誤刪。
  - 刪除與移除群組之後，Administrators 沒有剩下任何已啟用且未到期的本機帳號。網域成員無法確認，不計入。
- **保留檔案**: 只刪除帳號，不刪除使用者設定檔的目錄，並從 `ProfileList` 讀出位置印出。之後再建立同名帳號時，Windows 會用新的目錄。
- **Alternatives considered**: 以檔案帶入清單（多一個要準備與清理的檔案）；用 `net user`（密碼會出現在命令列，違反第 1 項）。

## R4. 預設密碼的判斷與提醒

- **Decision**: 比對密碼的變更時間（`PasswordLastSet`），不靠登入。
  1. 腳本把某個帳號設為公開預設值後，讀回變更時間，記在該帳號專用的登錄機碼。
  2. 目前的時間與記錄相同，就是仍在使用公開預設值，要提醒。
  3. 時間不同表示改過密碼。為了分辨「又改回公開預設值」，以 `LogonUser` 驗證一次，結果與變更時間一起記下；同一個密碼不再驗證。
  4. 既有帳號沒有帶入密碼、也沒有記錄時，套用時同樣依第 3 點驗證一次。
- **避免鎖定**: 每次改密碼最多增加一次失敗紀錄。先讀取帳號鎖定門檻，門檻是 1 到 4，或讀不到門檻時不驗證，視為已改掉並記在使用說明的限制。
  - 理由：符合第 2 項。無法判斷時不提醒，因為密碼確實改過，持續提醒會違反 SC-004。
- **登入時的提醒**（只針對清單中的帳號）:
  - **本機與遠端桌面**: 排程工作 `provision-password-reminder`，以登入者的身分執行；觸發條件是登入，以及遠端與本機的重新連線。
    它執行 `%ProgramFiles%\provision\password-reminder.ps1`，要提醒時以內建的 `msg.exe` 在自己的工作階段顯示訊息，不等待使用者關閉。
  - **SSH 互動登入**: Windows 的 OpenSSH 預設使用 `cmd.exe`。在 `HKLM\SOFTWARE\Microsoft\Command Processor` 的 `AutoRun` 前面加入一段，
    只有 `SSH_TTY` 存在且這次登入還沒提醒過時才執行提醒程式。沒有終端機的 SSH 命令與 scp 不會多出輸出。原有的 `AutoRun` 內容保留在後面，還原時設回。
  - 使用者自行驗證的結果記在自己的 `HKCU\Software\provision`；一般使用者不能寫入機器層級的記錄。還原後會留下這個值，沒有其他作用。
- **執行結尾的提醒**: 單獨執行時由 `accounts.ps1` 在最後印出。整批執行時寫入 `PROVISION_NOTICE_FILE` 指定的檔案，由 `provision.ps1` 在結果清單與錯誤之後印出，
  所以一定是整趟輸出的最後，項目失敗時也一樣。`rds-host` 的寬限期提醒使用同一個方式。
- **實測（T012）**:
  - 以使用者群組（`S-1-5-32-545`、一般權限）為身分的工作，在登入與遠端重新連線時都在登入者自己的工作階段、以登入者的身分執行，
    `msg.exe <工作階段編號> /TIME:<秒>` 的結束碼是 0，視窗出現在桌面。登入後可能延遲數十秒；多人同時登入時各執行一次，
    所以工作的 `MultipleInstancesPolicy` MUST 是 `Parallel`。
  - SSH 互動登入時 `SSH_TTY` 是 `windows-pty`，`AutoRun` 會執行。`AutoRun` 在登入後再啟動的 `cmd.exe` 也會執行，
    所以要以環境變數記下這次登入已提醒過。
  - 在函式內執行 `exit 7` 時，內層與外層的 `finally` 都會執行，之後的程式不執行，結束碼仍是 7。結尾的提醒可放在外層的 `finally`。
  - 一般使用者能讀到自己的 `PasswordLastSet` 與帳號鎖定門檻，也能以 `LogonUser` 驗證自己的密碼；密碼不同時代碼是 1326，
    失敗次數加 1。所以提醒的小程式不需要提升權限。
- **由實測決定的細節**:
  - `password-reminder.cmd` 只含 ASCII，不加 BOM：`cmd.exe` 會把 BOM 當成命令的一部分。它只呼叫同目錄的 `.ps1`。
  - `AutoRun` 加入的內容放在括號內再以 `&` 接上原有的內容，所以沒有 `SSH_TTY` 時，原有的內容仍會執行。
  - 提醒 MUST 含英文 `public default password`，實測工具以它判定（contracts/test-cases.md「`ssh` 的 `expect`」）。
- **已知限制**: 使用者把 OpenSSH 的 `DefaultShell` 改成其他程式時，SSH 不會出現提醒；本專案不設定它，套用時若已改過就警告。
- **Alternatives considered**: 每次登入都嘗試預設密碼（違反第 2 項）；讀取 SAM 的雜湊比對（形同傾印密碼，會觸發防毒）；
  只留標記而不看時間（改密碼後仍會提醒）；下次登入強制更改（遠端桌面會無法登入，也不是提醒）；`Run` 機碼（重新連線時不會執行）。

## R5. 開啟內建的遠端桌面

- **Decision**: `accounts`、`termwrap`、`rds-host` 各自確認遠端桌面已開啟：`fDenyTSConnections` 為 0、服務執行中，
  並建立自己的防火牆規則 `provision-rdp-<項目>`（實際的遠端桌面埠、TCP、全部設定檔）。網路層級驗證（NLA）維持原本的設定。
- **與 US3-1「內建的遠端桌面不變」的關係**: FR-001、US1-1 與 SC-001 要求帳號能以遠端桌面登入，而 Windows 預設關閉遠端桌面，所以一定要開啟。
  US3-1 屬於多人同時連線，解讀為沒有安裝 TermWrap 或角色時，仍使用系統內建的服務與連線數限制；`accounts` 不更動這兩者。
- **還原**: 每項只刪除自己的規則。套用前就開啟的，還原時不改動；套用前是關閉的，設回關閉。
  - 整批還原的順序與套用相反，最後由 `accounts` 設回關閉。單獨先還原 `accounts` 時遠端桌面會關閉，訊息要說明。
- **政策**: 群組原則已禁止遠端桌面時停止並說明，不改寫政策。
- **Alternatives considered**: 獨立成一個項目（`accounts` 單獨執行時會缺前置，違反原則 VIII）；啟用內建的防火牆規則群組（要逐條記錄與設回）。

## R6. `logon-settings`

- **Decision**: 使用 Windows 內建的 Active Setup。每個設定一個元件，登錄在 `HKLM\SOFTWARE\Microsoft\Active Setup\Installed Components\{固定的 GUID}`。
  元件呼叫 `%ProgramFiles%\provision\logon-settings.ps1 <設定>` 寫入目前使用者的 `HKCU`。
- **Rationale**:
  - 它在使用者登入、桌面出現之前執行，並在使用者自己的登錄記下已執行，所以每個使用者只套用一次，註冊之後才建立的帳號也會套用（實測見下）。
  - 註冊只寫機器層級的值，能以 SYSTEM 執行（US2-6）。
  - 每個設定各有元件，之後補註冊另一項時，已套用過的設定不會再執行一次。元件的版本固定不變，才不會重新套用。
- **指定其中幾項**: `PROVISION_LOGON_SETTINGS`，以逗號分隔 `this-pc`、`file-extensions`、`taskbar-thumbnails`；沒有設定時是全部。
- **以系統身分套用時拒絕**: 小程式看到目前是 SYSTEM 就以 1 結束，不寫入任何值。
- **設定值**: 見 [data-model.md](./data-model.md#登入設定)。
- **工作列縮圖**: 採用 `ExtendedUIHoverTime`。它是使用者層級的值，使用者可以自行改回，符合 FR-008；沒有查到微軟的文件，依據是下面的實測。
  - 備案（沒有用到）：`Taskband` 的 `NumThumbnails`。
  - 查證：微軟有文件的做法是使用者政策 `TaskbarNoThumbnail`。它在政策機碼內，一般使用者不能自行改回，只作為最後的選擇，並要把限制寫回本文件。
  - 三者在某個系統都無效時，FR-007 在該系統做不到，實作 MUST 停止並回報，不得宣稱支援。
- **實測（T012，四個系統）**: Active Setup 對每個登入的帳號各執行一次（同時登入的三個帳號也是），三個值都寫入使用者的登錄，
  檔案總管開啟「此電腦」。`ExtendedUIHoverTime` 有效：在工作列圖示停留 4 秒，有值時只有文字提示，刪除值並重新啟動檔案總管後同樣的動作出現縮圖。
- **實測（T021，四個系統）**: 以 `-WindowStyle Hidden` 執行小程式的 `StubPath` 在使用者第一次登入時都有效；使用者改過的值在再次登入後保留，還原後才登入的新使用者不套用。
- **還原**: 移除元件與小程式，不碰任何使用者的值。使用者的已執行記號會留下，所以還原後再套用，已套用過的使用者不會再次套用，符合「只套用一次」。
- **Alternatives considered**: 登入時的排程工作加自己的記號（桌面已出現，要重新啟動檔案總管）；修改預設使用者的登錄檔（既有使用者不會套用）；
  群組原則（每次都強制）。

## R7. `hide-shutdown`

- **Decision**: 設定 `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer` 的 `NoClose` 為 1，套用後新登入的工作階段生效。
- **Rationale**:
  - 查證（Policy CSP「ADMX_StartMenu」）：`NoClose` 會移除開始功能表與安全性畫面的關機、重新啟動、睡眠與休眠，正是 FR-014 的範圍。
  - 文件只列為使用者層級。寫在 HKLM 對全部使用者有效（實測）。
- **實測（T012，四個系統，以截圖確認）**: 開始功能表的電源選單沒有關機與重新啟動，遠端工作階段只剩「中斷連線」（Windows 11 與 Server 2025 另有鎖定或登入選項）；
  刪除值後兩者重新出現。Ctrl+Alt+Del 畫面仍有電源圖示，按下後顯示「There are currently no power options available」。
- **沒有用到的備案**: 同一機碼的 `HidePowerOptions`。查證：文件列為裝置層級，但也會移除登入畫面的電源按鈕，超出 FR-014。
- **Alternatives considered**: 移除使用者的關機權限（會限制指令，FR-014 明文排除）。

## R8. `termwrap`

### 固定的版本與檔案

- **Decision**: v0.7 的 `TermWrap-0.7.zip`，只取 `x64/TermWrap.dll` 與 `x64/Zydis.dll`，放在 `%ProgramFiles%\provision\termwrap\`。
  網址與雜湊見 [data-model.md](./data-model.md#termwrap-的固定值)。不使用 `UmWrap` 與 `EndpWrap`：spec 排除攝影機、USB 與錄音轉送。
- **沒有前置元件**: 查證兩個 DLL 的匯入表只有 `KERNEL32`、`ADVAPI32`、`msvcrt` 與 `Zydis`，都由系統或 zip 提供。上游 v0.7 的說明仍寫需要 Visual C++，與檔案不符。
  - 實測若仍無法載入，才加入微軟的 x64 套件，並依 FR-010 固定版本。查證並量測過的備用值：14.52.37025，
    SHA-256 `7aca0477c32519e54d888102ecf02495c8c05f83d61858a73bf75958ddc29835`，由 `https://aka.ms/vc14/vc_redist.x64.exe` 轉址取得。

### 確認授權風險

- **Decision**: 環境變數 `PROVISION_TERMWRAP_ACCEPT_RISK`，值 MUST 是 `yes`。每次套用都要帶入；沒有時印出風險與帶入方式，以 1 停止，不下載。還原不檢查它。
- **Rationale**: 固定的 `param` 不能增加參數；環境變數能經整批執行傳入，不必等待輸入。旗標或 `-Only` 都不算確認。
- **選單**: 勾選 `termwrap` 時網頁顯示風險與另一個確認方塊。確認後，產生的指令只在該次執行期間設定這個變數，結束就移除。
  沒有確認時指令不含這一項，網頁標明「termwrap：略過（沒有確認授權風險）」；還原不需要確認。

### 安裝與還原

- **套用的順序**: 系統檢查 → 風險確認 → 是否已生效 → 下載並比對 → 記錄原值 → 放入檔案 → 開啟遠端桌面 → 切換服務 → 確認生效。
- **切換服務**: 把 `TermService` 的 `ServiceDll` 改成 `TermWrap.dll`，再重新啟動該服務與相依的服務。查證：v0.7 載入系統的 `termsrv.dll` 後只修改記憶體。
  - 服務與其他服務共用行程時，先改為獨立行程，否則重新啟動不會重新載入；原本的類型列入原值並還原。
    實測：兩個用戶端的類型都是共用（`Type`=32），但行程中只有這個服務，只重新啟動就會載入新的 DLL。所以不改類型；
    沒有重新載入時，生效的第二個條件不成立，會設回。類型仍列入原值供核對。
  - `ServiceDll` 在套用前就不是系統的 `termsrv.dll` 時停止：可能已有其他 RDP Wrapper，無法保證還原。
- **連線中斷**: 切換由一次性的 SYSTEM 排程工作執行，包含確認與失敗時設回，所以前景因連線中斷而結束也會完成。還原使用 006 已有的 `RestoreRunner`。
- **失敗時的處理**: 套用中任何一步失敗，都設回原值、重新啟動服務、確認遠端桌面可用並移除檔案，狀態設為 `restored`，再以 1 結束。
  狀態與記錄由腳本自己呼叫共用區段既有的函式處理，不修改 `common.ps1`。
- **還原不依賴 TermWrap 的檔案**: 只設回 `ServiceDll` 並啟動服務，所以防毒移除檔案後仍能在本機還原。

### 判斷是否已生效

- **Decision**: 三項都成立才算生效：
  1. `TermService` 執行中，遠端桌面的埠正在接聽。
  2. 該服務的行程載入了我們目錄內的 `TermWrap.dll`，兩個檔案的雜湊相符。
  3. 該行程記憶體中 `termsrv.dll` 的程式區段，與磁碟上的檔案不同，且不同處是 v0.7 開放多個使用者時寫入的位元組。
- **Rationale**: 查證 v0.7 的原始碼：找不到要修改的位置時只輸出偵錯訊息，服務仍正常執行，也沒有事件記錄。只看 DLL 是否載入會誤判為成功。
  固定的位元組來自 v0.7 的 `DefPolicyPatch`，所以換版本時要一起更新。
- **限制**: 這只證明關鍵的修改已寫入。實際能否兩人同時連線由 FR-017 的實測確認，兩者的結果要一致。
- **實測**: 兩個用戶端以 SYSTEM 都能啟用 `SeDebugPrivilege` 並讀取服務的記憶體，安裝前找不到上述位元組，安裝後找得到。
  不能讀取時仍視為無法確認並還原，不得當成生效。

### 防毒

- **Decision**: 放入檔案後、切換後各確認一次檔案仍在且雜湊相符；不符時還原並說明可能被防毒攔截。不讀寫 Defender 的設定。
- **實測**: 見下表，兩個用戶端都沒有被攔截。限制：Defender 的病毒碼是底層映像內附的版本（Windows 11 是 2023-12），
  較新的病毒碼仍可能攔截，所以使用說明 MUST 保留這個風險。之後若在預設環境被攔截，MUST 回報維護者，不得以排除清單處理。

### 實測結果（T010）

以探測腳本安裝 v0.7 的兩個 DLL、改寫 `ServiceDll`，再只執行 `Restart-Service TermService -Force`：

| 項目 | `windows-10-22h2` | `windows-11-24h2` |
|---|---|---|
| Defender 即時防護預設開啟時 | 檔案仍在，偵測紀錄 0 筆 | 檔案仍在，偵測紀錄 0 筆 |
| 重新啟動服務的時間 | 約 1.3 秒 | 約 2.1 到 2.3 秒 |
| 三個生效條件都成立 | 約 1.6 秒後 | 約 3 秒內 |
| 需要重開機、Visual C++ 套件、改成獨立行程 | 都不需要 | 都不需要 |
| 兩個帳號同時使用中 | 是 | 是 |

- `Visual C++` 的備用做法不採用，腳本不下載它。
- Windows 10 第一次測試時，兩個用戶端在同一瞬間連線，其中一個立刻被結束：工作階段管理員記錄
  「transitioning from CsrConnected in response to EvCsrInitialized」，代碼 `0x80004001`。
  錯開時間，以及之後兩次再同時連線都成功。原因沒有查明；發生時重新連線即可。實測工具改為每個用戶端間隔 5 秒。

- **實測（T029，兩個用戶端）**: 在遠端桌面工作階段內安裝與還原時連線會中斷，但 SYSTEM 工作都完成並清除自己；刪除兩個 DLL 後仍能還原；
  模擬的不支援版本與檔案被移除都回到套用前的狀態，之後仍可遠端登入。乾淨系統還原後服務停在「已停止、手動」。

- **Alternatives considered**: 替換磁碟上的 `termsrv.dll`（FR-010 禁止）；只設定 `fDenyTSConnections` 與單一工作階段的值（不能讓兩人同時連線）；
  自行編譯 TermWrap 最新的原始碼（repo 不放執行檔，目標機器也沒有編譯環境）。

## R9. `rds-host`

- **Decision**: 以 `Install-WindowsFeature -Name RDS-RD-Server` 安裝，不自動重新啟動；結尾說明要重開機。安裝前後比對已安裝的功能，把這次新增的記在 `Installed`，
  還原時只以 `Uninstall-WindowsFeature` 移除它們，套用前就有的角色保留。
- **設定的帶入**:

  | 環境變數 | 值 | 寫入 |
  |---|---|---|
  | `PROVISION_RDS_LICENSING_MODE` | `per-device` 或 `per-user` | `LicensingMode` 為 2 或 4 |
  | `PROVISION_RDS_LICENSE_SERVERS` | 逗號分隔的主機名稱或 IP | `LicenseServers` |
  | `PROVISION_RDS_MULTIPLE_SESSIONS` | `allow` 或 `deny` | `fSingleSessionPerUser` 為 0 或 1 |

  - 都寫在 `HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services`。查證：前兩項的政策與 `fSingleSessionPerUser` 都在這個機碼；
    由系統內的 `TerminalServer.admx` 核對：`LicenseServers` 是 `text` 元素，也就是 `REG_SZ`，多個伺服器以逗號分隔；
    `LicensingMode` 是 `DWORD` 2 或 4；`fSingleSessionPerUser` 啟用是 1、停用是 0。
  - 前兩項要一起帶入。沒有帶入或空字串時不改動；值不正確時在改動前停止。
- **讀回**: 除了機碼，另以 `Win32_TerminalServiceSetting` 讀取實際的授權模式與授權伺服器；重開機後兩者都要相符。
- **寬限期**: 套用後沒有任何授權伺服器時，結尾提醒需要 RDS CAL、寬限期 120 天，以及到期後會拒絕連線（查證：微軟文件寫明 120 天）。
  能讀到剩餘天數時一併印出，已過期時說明連線會被拒絕。只讀取，不刪除或重設。離線檢查禁止腳本出現寬限期的機碼路徑 `RCM\GracePeriod`；讀取剩餘天數使用 `Win32_TerminalServiceSetting` 的方法，不讀機碼。
- **每使用者模式**: 沒有加入網域時警告該模式需要 Active Directory，仍依指定設定。
- **沒有 Connection Broker**: 查證：微軟文件支援這個做法，但不提供 RemoteApp 與網頁入口，spec 也不需要它們。
- **實測（T011，沒有網域）**:
  | 項目 | `windows-server-2022` | `windows-server-2025` |
  |---|---|---|
  | 新增的功能 | `Remote-Desktop-Services`、`RDS-RD-Server` | 相同 |
  | 安裝後、重開機前 | `InstallState` 已是 `Installed`，`TerminalServerMode` 仍是 0 | 相同 |
  | 重開機後三個帳號同時使用中 | 是 | 是 |
  | 三人連線時的可用記憶體（共 4 GiB） | 約 1.2 GB | 約 1.6 GB |
  | `GetGracePeriodDays` | `DaysLeft`=119 | 相同 |
  | `GetSpecifiedLicenseServerList`，沒有設定時 | `ReturnValue`=0，空清單 | 相同 |

  - 所以是否等待重開機要比對 `InstallState` 與 `TerminalServerMode`，只看前者會誤判。
  - 授權的三個政策值寫入後，`Win32_TerminalServiceSetting` 立即讀到，不需要重新啟動服務；沒有設定時 `LicensingType` 是 5。
    允許多個工作階段後，同一帳號的兩個連線得到兩個工作階段。
  - 移除角色時 Windows 會在 `HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server` 寫入 `fDenyTSConnectionsBackup`=0，重開機時把 `fDenyTSConnections` 改成 0。
    沒有查到微軟的文件。逐一實測（Server 2025）：先關閉遠端桌面再移除角色、還原後刪除這個值，重開機後都仍被開啟；把它改成 1 才維持關閉，而且重開機後它會消失。
    所以開啟與還原遠端桌面的共用函式在這個值存在時把它改成目前的設定；放在共用函式是因為整批還原時 `accounts` 在 `rds-host` 之後才關閉遠端桌面。
  - 移除角色後，重開機前的 `InstallState` 是 `Available`；重開機後兩個功能與套用前相同。不允許多個工作階段的設定不必重開機就生效。
  - 剛開機時 `Get-WindowsFeature` 偶爾失敗（DISM `0xc0040009`，Server 2025 出現一次），所以讀取功能時重試，最多約 50 秒。
  - 重開機後 Server 2025 會先顯示「Customizing features for you」；第一次登入因此較慢，最久約 3 分鐘才全部可用。
- **Alternatives considered**: 完整的 RDS 部署（需要網域與 Connection Broker）；`Add-RDServer`（同樣需要部署）。

## R10. 整批執行、選單與狀態檢查

- **旗標**: `termwrap` 與 `rds-host` 是 `false`，其他是 `true`。工具以固定的清單檢查這兩項 MUST 為 `false`。開啟的方式是修改整包內的 `flags.json` 或使用 `-Only`；
  還原它們時也一樣。
- **適用的系統**: `menu.json` 只列出適用的系統。整批執行時不適用的項目列為略過；單獨執行時在改動前拒絕，結束碼 3，並指出適用的另一項。
- **狀態檢查**: 四個系統都能執行，依系統列出 FR-013 的項目，每項一行。能讀出全部狀態就以 0 結束，即使沒有安裝；無法讀取時以 1 結束。
- **指紋**: `remote-desktop-status` 只看自己的檔案；它不執行其他項目。
- **Alternatives considered**: 狀態檢查以結束碼表示是否生效（沒有安裝是正常狀態，會被無人值守的呼叫端當成失敗）。

## R11. 實機驗證

- **Decision**: 在 006 的案例格式增加 `steps` 流程，由維護者機器上的工具依序執行「執行腳本、重開機、遠端連線、中斷、SSH 登入」等步驟，
  格式見 [contracts/test-cases.md](./contracts/test-cases.md)。原有的 `roundtrip` 與 `script` 不變。
- **遠端桌面用戶端**: 重用 005 的 `Xvfb` 與 `xfreerdp3` 啟動方式，密碼只由標準輸入傳入。QEMU 多轉送一個只聽 `127.0.0.1` 的埠到 VM 的 3389。
- **同時連線的判定**: 經序列埠在 VM 內列舉工作階段，要求每個帳號各有一個使用中的工作階段，並持續 30 秒；不以用戶端行程存在判定。
  還原後的反向檢查是兩個帳號在時限內不曾同時為使用中。
- **登入設定**: 以遠端桌面登入後，經序列埠讀取該使用者已載入的登錄。畫面是否真的沒有縮圖與關機選項，在四個系統各以截圖人工確認一次並寫回本文件。
- **測試密碼**: 每台 VM 隨機產生，只經環境變數送入 VM，不寫入案例、紀錄或輸出。
- **不支援的內部版本與防毒攔截**: 不能在 VM 內真的製造，所以以替換固定位元組的腳本複本，以及在放入後立即刪除 DLL 來模擬。案例名稱與紀錄不得宣稱是真正的攔截。
- **每個項目在每個系統的要求**: 適用的系統至少一個 `roundtrip`；不適用的系統至少一個驗證拒絕的 `script`（FR-017）。
- **資源**: 查證：四個底層都已存在，可用空間 45 GB。實測：`rds-host` 的三個工作階段在 4 GiB 記憶體足夠（R9）。
- **同時執行的 VM**: 最多三台，不同系統以 `--platform` 分開執行。實測（2026-12-31，`accounts`）：每台 VM 的 QEMU 常駐記憶體約 4 GB，
  overlay 通常不到 3 GB，兩台合計最多約 9 GB；三台同時執行時 8 核主機的負載約 5 到 6。維護者的機器約有 21 GB 可用記憶體。
  每台 VM 使用自己的暫存目錄與隨機埠，紀錄依腳本與系統各寫一個檔案，所以不互相影響。原定一次一台的理由只是磁碟與記憶體未量測。
- **上次執行時間不可靠**: 實測 Windows 10 的 `LastRunTime` 比工作排程器事件記錄的啟動時間早 4.5 到 30 秒，所以案例改用事件判斷提醒的工作是否執行完。
- **用戶端的等待時間**: 實測授權伺服器是無法連線的位址時，Server 2022 重開機後的第一次登入超過 FreeRDP 預設的 9 秒才回應，用戶端自行放棄。
  所以工具把用戶端的上限設為 120 秒；這不改變判定的條件。
- **有終端機的 SSH 登入**: 實測標準輸入提早關閉時，Windows 11 的 sshd 會結束終端機，`AutoRun` 的提醒與後面的命令來不及執行，所以工具保持輸入開啟到登入結束。
- **Alternatives considered**: 由 VM 內連到自己（Windows 用戶端會拒絕連到本機，也不經過網路）；只檢查機碼（FR-017 要求實際連線）。

## 實測：原始值

2026-12-31 由四個乾淨的底層讀取，供「記錄遺失時的預設值」內嵌。四個系統都相同的：

| 項目 | 值 |
|---|---|
| `HKLM\SYSTEM\CurrentControlSet\Control\Terminal Server` 的 `fDenyTSConnections`、`fSingleSessionPerUser` | `DWORD` 1 |
| `HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services` | 機碼存在；`LicensingMode`、`LicenseServers`、`fSingleSessionPerUser` 不存在 |
| `HKLM\SOFTWARE\Microsoft\Command Processor` 的 `AutoRun` | 機碼存在，值不存在 |
| `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer` 的 `NoClose` | 機碼存在，值不存在 |
| `TermService` 的 `ServiceDll` | `REG_EXPAND_SZ`，`%SystemRoot%\System32\termsrv.dll` |
| `TermService` 的類型、啟動方式、狀態 | `Type`=32（共用）、手動、已停止；開啟遠端桌面後才執行 |
| 登入設定的三個元件、`%ProgramFiles%\provision` | 不存在 |

不同的（影響密碼的檢查）：

| 系統 | `PasswordComplexity` | 最短長度 | 帳號鎖定門檻 |
|---|---|---|---|
| `windows-10-22h2` | 0 | 0 | 0（不鎖定） |
| `windows-11-24h2` | 0 | 0 | 10 |
| `windows-server-2022` | 1 | 0 | 0（不鎖定） |
| `windows-server-2025` | 1 | 0 | 10 |

## 實測結果（T032 到 T038）

2026-12-31 以 `tools test windows-vm` 在四個系統執行，15 支腳本共 60 份通過紀錄，都符合目前的內容。

- `hide-shutdown`：以遠端桌面登入的使用者，在自己的工作階段向 Shell 查詢政策，套用後是隱藏，還原後的登入是沒有隱藏。
- `provision`：預設旗標執行十項，不執行 `termwrap` 與 `rds-host`，兩者的狀態不變；預設密碼的提醒是 stdout 的最後一行，
  有項目失敗時也在錯誤之後；帶入的密碼沒有出現在輸出。
- `menu`：依系統列出項目；用戶端的網頁含授權風險與沒有預先勾選的確認方塊，確認後的指令語法正確。沒有測試瀏覽器內的操作。
- `accounts`：遠端桌面的共用函式在 T029 修正後指紋改變，所以重測；全部案例通過。

### 畫面確認

2026-12-31 到 2027-01-01 由監督流程的代理程式在四個系統各一台新的測試 VM 套用最終腳本，以遠端桌面登入 `bigred` 操作並截圖；
不是由維護者親自操作。

| 項目 | 結果 |
|---|---|
| 登入提醒 | 四個系統都出現中英文的提醒視窗。Windows 11 第一次登入時，開始功能表先開啟，視窗稍後才出現 |
| 工作列縮圖 | 四個系統停在檔案總管圖示上 5 秒，都沒有出現縮圖；Windows 10 與 Server 2022 只出現文字提示 |
| 開始功能表的電源 | 都沒有關機、重新啟動與睡眠。Windows 10 與 Server 2022 只有「中斷連線」；Windows 11 另有「鎖定」，Server 2025 另有「登入選項」 |
| Ctrl+Alt+Del 的電源 | 四個系統的電源圖示仍在，點開只有「中斷連線」 |
| 用戶端的 Defender | 沒有改動 Defender 的設定，安裝後狀態檢查是檔案完整、已生效 |
| Server 的授權提示 | 沒有設定授權伺服器時，Server 2022 登入後 Windows 顯示「授權模式沒有設定，119 天後停止」，屬於寬限期的正常提示；Server 2025 登入時沒有出現 |
| 選單的授權風險（Windows 10） | 勾選 `termwrap` 而不確認時，顯示略過，指令不含 `termwrap`；確認後指令包含它，在系統管理員的 PowerShell 執行成功，風險變數在執行後已移除 |

### 仍待確認

- 較新的 Defender 病毒碼是否攔截 TermWrap（R8「防毒」），以及 Windows 更新後 TermWrap 是否仍有效。
- 需要 PowerShell 5.1 的單元測試與語法檢查只在 GitHub 的 `windows` 工作執行，推送前沒有結果。
- 密碼到期後能否由遠端桌面登入更改（R3）；建立的帳號不會到期，所以不影響本功能。
- RDS 寬限期到期後的行為只有微軟文件的依據，沒有實測；超過三個帳號的同時連線也沒有測過。

## 查證的來源

- TermWrap v0.7：GitHub 的發佈頁、該標籤的 `README.md`、`DllMain.cpp`、`Patch.cpp`，以及自行下載的 zip。
- 微軟文件：Policy CSP 的 `ADMX_StartMenu`、`ADMX_Taskbar`、`ADMX_TerminalServer`；「Install Remote Desktop Session Host role service … without Connection Broker」；
  「RDS CAL」；「Password must meet complexity requirements」。
- 本階段的網頁搜尋沒有權限，所以沒有搜尋其他人的使用經驗；凡是依賴它的內容都標為待實測。
