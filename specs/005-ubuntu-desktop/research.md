# Research: Ubuntu 桌面環境與桌面軟體

**Date**: 2026-12-30 | **Spec**: [spec.md](./spec.md) | **Plan**: [plan.md](./plan.md)

標「實測」的內容是 2026-12-30 在 Ubuntu 22.04、24.04、26.04 用完即丟的一般容器或 Incus 系統容器得到的結果；沒有另外說明時三個版本都相同。
標「查證」的內容是同一天讀取上游套件庫、發佈頁或下載檔的結果。標「舊腳本」的內容來自舊 `provision` repo 的 `ubuntu/package/`。
標「待確認」的內容沒有依據，實作時 MUST 先確認。這次沒有在 VM 測過。

## plan-input 逐項對照

執行 plan 前已逐項與 constitution v1.1.0、spec 及其他 [constraint] 項目比對，沒有發現衝突。

| # | 項目 | 比對結果 | 如何遵守或考量 |
|---|---|---|---|
| 1 | [constraint] 密碼以環境變數帶入，不接受命令列參數 | 與 FR-004、002 的約定一致 | `PROVISION_RDP_PASSWORD` 與 `PROVISION_BIGRED_PASSWORD`；有任何參數就停止（R4）。實測用戶端的密碼也由標準輸入傳入（R12） |
| 2 | [constraint] 附帶內容內嵌在 .sh 腳本，不改變 001 發佈檔案的範圍 | 與原則 X、001 的發佈範圍一致 | 全部是 `linux/lib/*.sh` 內的 here-document；不放圖示等其他檔案（R2） |
| 3 | [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對 | 與原則 IX 一致 | Mozilla、Google、Microsoft、Lens 四把都比對主金鑰指紋；並阻止 Chrome 套件自行加入沒有比對過的來源（R7） |
| 4 | [constraint] 實測沿用 002 的多案例功能並增加遠端桌面登入 | 與 FR-027（002）一致 | 案例的 `logins` 增加 `via: rdp`；流程、判定、指紋與紀錄不變（R12） |
| 5 | [constraint] 維護工具只用 Python 標準函式庫 | 與原則 X 一致 | 連線轉送用 `socket` 與 `threading`；FreeRDP、Xvfb、xdotool 是外部命令，與 Podman 相同 |
| 6 | [constraint] 三份清單 MUST 與規格「確定的清單」完全相同 | 與 FR-010、FR-011、FR-013 一致 | [data-model.md](./data-model.md#確定的清單) 逐項照抄，單元測試比對 spec 與腳本。實測：五個原則名稱都存在於 Chrome 159，六個擴充功能都能安裝 |
| 7 | [not-a-constraint] 自動驗證需要用戶端；之後安裝 FreeRDP，已有 Xvfb 與 xdotool | 與 SC-001 一致 | 採納。套件是 `freerdp3-x11`，命令是 `xfreerdp3`；目前還沒有安裝，實測前要先裝（R12） |
| 8 | [not-a-constraint] 不沿用 qterminal_drop 與 x11vnc | 與確定的清單一致 | 採納。查證：三個版本的檔名都是 `qterminal-drop.desktop` |
| 9 | [not-a-constraint] 不沿用 CommandLineFlagSecurityWarningsEnabled 與四個 PrivacySandbox 原則 | 與確定的清單、FR-012 一致 | 採納。忽略憑證錯誤時，Chrome 自己的警告列也會保留（R8） |
| 10 | [not-a-constraint] 移除「終結內容農場」與 task.vscode-task | 與確定的清單一致 | 採納 |
| 11 | [not-a-constraint] shell-format 不再固定在 7.2.5 | 與 FR-018 一致 | 採納。實測裝到 7.2.8，沒有發現問題 |
| 12 | [not-a-constraint] 舊的 images 以 LXQt 腳本建置映像，要標示供映像建置使用 | 與 US1-8 一致 | 採納。查證舊的 `images` 也用 XFCE 腳本建置映像，所以兩支都標示；其他腳本沒有取用的依據，不標示 |
| 13 | [not-a-constraint] 勾選安裝器讀取 001 產生的 index.tsv | 與 FR-006 一致 | 採納。`index.tsv` 在下載的整組內，不必另做清單（R6） |
| 14 | [not-a-constraint] 桌面安裝不能直接在 infra 的 runcmd 內執行 | 與 002 的契約一致 | 採納。一開始就呼叫既有的 `provision_refuse_in_cloud_init`，在改動前停止；用法寫在契約 |
| 15 | [not-a-constraint] Chrome 與 VS Code 的擴充功能列入例外清單 | 與原則 IX、FR-018 一致 | 採納，見 [data-model.md](./data-model.md#例外清單) |
| 16 | [not-a-constraint] IntelliJ IDEA 開放原始碼版是否等同 Community，待確認 | 與 FR-014 一致 | 已查證：2026.3.2 的 `product-info.json` 是 `productCode: IC`，資料目錄是 `IdeaIC2026.3`，就是 Community 的識別；內含 Java、Kotlin、Groovy、Gradle、Maven、Git 等外掛。沒有與舊版逐一比對外掛（R9） |

## R1. 腳本的切分與名稱

- **Decision**: 只有 Ubuntu，共 11 支：`lxqt`、`xfce`、`chrome`、`vscode`、`intellij-idea`、`gitkraken`、`lens`、`postman`、`gpicview`、`vlc`、`libreoffice`。
  勾選安裝器由 `lxqt` 安裝，不另設腳本。舊名稱只有 `intellij` 改為 `intellij-idea`。全部宣告三種環境。
- **Rationale**: FR-014 的軟體可逐一安裝，也讓勾選安裝器能逐項列出。桌面軟體不串接桌面，因為主機可能已有別的桌面；相依的函式庫由套件補齊。
- **Alternatives considered**: 獨立的安裝器腳本（FR-003 規定它跟著 LXQt，分開會多一個沒有人單獨使用的入口）。

## R2. 共用函式的位置

- **Decision**: 新增五個函式檔，不修改 `run.sh` 與既有的 `lib/`：

  | 檔案 | 提供 | 載入它的腳本 |
  |---|---|---|
  | `lib/desktop.sh` | 共同套件、工作階段設定、遠端桌面使用者、提醒、金鑰、等待網路 | `lxqt`、`xfce` |
  | `lib/desktop-installer.sh` | 勾選安裝器的程式、選單項目、隱藏的捷徑 | `lxqt` |
  | `lib/apt-source.sh` | 第三方套件庫的表、指紋比對、寫入來源 | `xfce`、`chrome`、`vscode`、`lens` |
  | `lib/user-settings.sh` | 找出 `/home` 的使用者、放入或重設預設設定 | `lxqt`、`xfce`、`chrome`、`vscode` |
  | `lib/desktop-apps.sh` | 固定版本的表、下載比對與取代、選單項目 | `vscode`（字型）、`intellij-idea`、`gitkraken`、`postman` |

- **Rationale**: 修改 `lib/system.sh` 或 `lib/account.sh` 會讓 002 到 004 的紀錄失效。
- **已知代價**: 金鑰比對、下載比對與 003、004 有相似的程式，理由與 004 的 R2 相同。

## R3. 桌面與遠端登入

- **Decision**: 套件清單見 [data-model.md](./data-model.md#桌面套件)，使用 `--no-install-recommends`。做法：
  1. 沿用 xrdp 套件的 `startwm.sh`，它會執行 `/etc/X11/Xsession`；以 `update-alternatives --set x-session-manager` 選擇桌面。
  2. `/etc/X11/Xsession.d/21provision-desktop` 只在有 `XRDP_SESSION` 時設定 zh_TW 語系與 fcitx5 的環境變數。
  3. `/etc/xdg/autostart/provision-fcitx5.desktop` 啟動輸入法。
  4. LXQt 的使用者設定 MUST 指定 `window_manager=openbox`。
- **Rationale**: 實測：在系統容器以 `xfreerdp3` 登入後，LXQt 與 XFCE 在三個版本都進入桌面，語系是 zh_TW，`fc-match sans` 是 Noto Sans CJK TC，
  並以注音鍵 `su3cl3` 在視窗中輸入「你好」。過程中的發現：
  - 只裝 `fcitx5-frontend-gtk3` 時，24.04 與 26.04 的 zenity 收到的是 `su3cl3`，因為它改用 GTK 4；加裝 `fcitx5-frontend-gtk4` 後正常。
  - 沒有指定視窗管理員時，第一次登入停在工作階段程式，面板與輸入法都沒有啟動。
  - 002 的 `/etc/profile.d/provision-locale.sh` 在非 SSH 登入設為 en_US。`startwm.sh` 先讀 `/etc/profile`，所以要在之後的 `Xsession.d` 改成 zh_TW。
- **不沿用舊腳本的項目**: 改寫 `startwm.sh`、`Xwrapper.config` 放行任何人啟動 X、修改 PAM、`xserver-xorg-legacy`、`xtightvncviewer`。實測沒有它們也能登入，且前兩項會改動套件的設定檔。
  XFCE 的舊清單隱藏的捷徑也不沿用，因為規格只限 LXQt。
- **同一台主機兩種桌面**: 後安裝的那一種成為遠端登入的桌面，輸出會寫明。規格沒有要求並存時的選擇方式。
- 26.04 在有 `TERM` 但沒有終端機時，`ssl-cert` 套件設定失敗（實測）；既有的 `provision_install` 已移除 `TERM`，所以一律經由它安裝，直接執行 `adduser` 時也要移除。
- **字型**: `fonts-noto-cjk`，三個版本都有，繁體字形正確；不沿用只有一種字形的文泉驛。
- **Alternatives considered**: GNOME 遠端桌面或 VNC（規格指定 LXQt 與 XFCE；`images` 也已使用 xrdp）。

## R4. 遠端桌面使用者

- **Decision**: `PROVISION_RDP_USER` 預設 `bigred`，`PROVISION_RDP_PASSWORD` 選填。
  - 名稱是 `bigred` 時，由一鍵基準的 `bigred.sh` 建立；`PROVISION_RDP_PASSWORD` 視同 `PROVISION_BIGRED_PASSWORD`，兩個都帶入且不同時在改動前停止。
  - 其他名稱在一鍵基準之後由 `lib/desktop.sh` 建立，沒有帶入密碼時使用相同的公開預設值。
  - 名稱不合規則、是 `root`，或既有帳號的 UID 不在 1000 到 59999 之間時，在改動前停止。
- **Rationale**: 兩個帳號的密碼可分別帶入（FR-004），而同一個帳號只有一個密碼，不一致時無法判斷要用哪個。
- 空的 `PROVISION_RDP_PASSWORD` 視為錯誤，理由與 002 相同。

## R5. 預設密碼的提醒

- **Decision**: 判斷一律比對目前的雜湊，與 002 相同。
  - 結尾：`lxqt`、`xfce` 在 stdout 的最後一行提醒，中途失敗時也會。
  - 圖形桌面：`/etc/xdg/autostart/provision-password.desktop` 在每次登入時以 `zenity --warning` 顯示。
  - `bigred` 沿用 002 的判斷程式與 console、SSH 提醒；其他名稱另裝 `/usr/local/sbin/provision-rdp-password-check`、只允許不帶參數執行的 sudoers 規則，以及 `/etc/profile.d/` 的提醒。
- **Rationale**: `lib/account.sh` 只處理 `bigred`，修改它會讓既有紀錄失效。
- **已知影響**: 一鍵基準自己也會在它的結尾提醒，所以提醒 `bigred` 的文字在整趟輸出中會出現兩次；最後一行仍是提醒。指定其他使用者時，兩個帳號各自判斷。
- 判斷失敗時視為仍是預設密碼，與 002 相同。圖形提醒的顯示待確認。

## R6. 勾選安裝器

- **Decision**: 內嵌的 Bash 程式 `/usr/local/bin/provision-installer`，畫面用 `zenity`。以一般使用者執行，每一項以 `sudo -n` 執行。流程見 [data-model.md](./data-model.md#勾選安裝器)。
  - `lxqt.sh` 讀這一趟的 `VERSION`：來源是「指定」就把版本寫入 `/etc/provision/installer-version`，是「自動選」就寫空檔，每次開啟時才決定。
  - 開啟時以該版的 `run.sh download ubuntu` 下載整組到暫存目錄，清單與執行都用同一組。
- **Rationale**: 001 的入口已處理版本、校驗碼與整組下載，安裝器不必另寫一份版本規則；一次開啟只決定一次版本，符合原則 V。
- **結果的判斷**: 結束碼不是 0 為失敗，原因取最後一行 `錯誤：`；是 0 且有 `成功：` 為成功；是 0 但只有 `略過：` 為略過，原因取最後一行 `略過：`。
- **隱藏捷徑**: 在 `/usr/local/share/applications/` 放同名且 `Hidden=true` 的檔案。實測 LXQt 工作階段的 `XDG_DATA_DIRS` 把 `/usr/local/share` 放在 `/usr/share` 之前；
  套件更新不會還原它，也不必改動套件的檔案。系統上沒有的捷徑也先放入，之後裝了 xterm 仍會隱藏。選單實際沒有顯示，待確認。
- **已知影響**: 同一台主機另外裝了 XFCE 時，這四個捷徑在 XFCE 也不會出現。
- **Alternatives considered**: `yad`（兩個版本停在 0.40，zenity 已足夠）；移走套件的 `.desktop`（舊腳本的做法，套件更新後會再出現）。

## R7. 第三方套件庫與簽章金鑰（spec 留給 plan）

- **Decision**: 網址與指紋見 [data-model.md](./data-model.md#第三方套件庫)。流程沿用 004 的 R4：金鑰檔 MUST 剛好一把主金鑰且指紋相同，來源以 `signed-by` 限定，失敗時還原。
  其他來源檔已有同一個套件庫時，在改動前停止並寫明檔案。
- **Rationale**: 查證：四個來源的 `InRelease` 分別由這些主金鑰或其子金鑰簽署。Google 每年更換子金鑰，主金鑰不變，所以比對主金鑰，並在每次安裝時重新下載。
  指紋取自上游的 HTTPS 網站。
- **Chrome 會自行加入來源**: 實測直接安裝後，套件另外寫入 `google-chrome.sources`，網址不同，使用套件自帶、沒有經過比對的金鑰。
  先寫入 `/etc/default/google-chrome`，內容是 `repo_add_once="false"` 與 `repo_reenable_on_distupgrade="false"`，再安裝就不會加入；執行它的每日排程後也沒有（24.04）。
- **VS Code**: 實測已有來源時套件不再加入；另以 debconf 把 `code/add-microsoft-repo` 設為 `false`，不依賴這個行為。
- **Firefox**: 以 apt pin 讓 `firefox` 只取自 `packages.mozilla.org`，因為 Ubuntu 的同名套件會改裝 snap。實測 26.04 裝到 162.0.2 與繁中語言包。
- **Alternatives considered**: 直接下載 Chrome 的 `.deb`（舊腳本；沒有簽章比對）。

## R8. Chrome

- **Decision**: 原則寫入 `/etc/opt/chrome/policies/managed/provision.json`。使用者預設設定只有 `~/.config/google-chrome/First Run`，已有該目錄就略過。
  `PROVISION_CHROME_IGNORE_CERT_ERRORS=yes` 時，在 `/usr/local/share/applications/` 放入兩個 Chrome 選單項目的複本並加上 `--ignore-certificate-errors`；沒有指定時移除複本。
- **Rationale**: 實測 24.04 以自簽憑證的網站測試：沒有旗標時讀不到網頁內容，加上後讀得到。確定的清單沒有忽略憑證的原則，所以只能用啟動參數。
  放複本而不改套件的檔案，更新後仍有效，也能確實恢復成預設。查證：套件有 `google-chrome.desktop` 與 `com.google.Chrome.desktop` 兩個檔案。
- **已知限制**: 只影響從選單開啟的 Chrome。沒有帶入變數重跑會恢復憑證檢查，符合 FR-012。
- 舊腳本會刪除每個使用者的 Chrome 設定，違反 FR-016，不沿用。

## R9. 直接下載的軟體

- **IntelliJ IDEA Decision**: 2026.3.2，取自 JetBrains 在 GitHub 的發佈，放在 `/opt/intellij-idea`。實測下載檔的 SHA-256 與 GitHub 列出的相同。以 `product-info.json` 讀目前版本。
- **取代方式**: 沿用 004 的 R11：在同一個檔案系統準備並比對完成後才移開舊的，失敗時還原，成功後不留備份。壓縮檔約 860 MB。
- **GitKraken Decision**: 上游的固定網址會轉到最新版的 `.deb`，由轉址網址取得版本，與已安裝的相同就略過。實測 24.04 安裝 12.8.0 成功。
- **Postman Decision**: 由 `https://dl.pstmn.io/api/version/latest` 取得版本，壓縮檔放到 `/opt/postman`；目前版本讀 `app/resources/app/package.json`。查證時是 12.42.3。
- 這兩個沒有固定的校驗碼可比對，只由 HTTPS 保護；安裝前確認套件名稱與版本，輸出寫明實際版本，並列入例外清單。
- **Lens Decision**: 使用上游的套件庫。查證：套件庫只提供一個版本，所以列入例外清單，但有簽章。實測 24.04 安裝成功。

## R10. VS Code

- **Decision**: `code` 由 Microsoft 套件庫安裝。字型是 LXGW WenKai Mono TC 1.530，由固定版本的壓縮檔安裝到 `/usr/local/share/fonts/`。
  擴充功能以每個使用者自己的身分執行 `code --install-extension`，再以 `--list-extensions` 逐項確認。
- **誰會得到擴充功能與預設設定**: `/home` 中還沒有 `~/.config/Code` 與 `~/.vscode` 的使用者，或指定重設時的全部使用者。已有設定的使用者整個略過，
  因為重裝他移除過的擴充功能也是更動個人設定（SC-002）。
- **中途失敗**: 安裝擴充功能會先建立上述目錄，所以開始前寫入 `~/.config/provision/vscode-incomplete`，全部確認後才刪除；重跑時看到它就繼續做完。
- **Rationale**: 實測六個擴充功能都能以新使用者安裝。
- **預設設定**: 以舊專案的內容為起點。移除 `*.txt` 視為 shell 腳本的設定，因為那是配合舊 repo 的副檔名。
- 執行後才建立的使用者不會自動得到設定，要重跑一次；寫在契約。

## R11. LibreOffice、gpicview、VLC

- **Decision**: 都用 Ubuntu 的套件庫。LibreOffice 是 `libreoffice`、`libreoffice-l10n-zh-tw`、`libreoffice-help-zh-tw`、`libreoffice-gtk3`。
- **Rationale**: 三個版本都有繁中語言包與說明，可由 Ubuntu 更新安全問題，也不必下載上游三個大檔。介面語言跟隨桌面的 zh_TW。
- **已知代價**: 版本隨 Ubuntu 不同（7.3、24.2、26.2）。規格沒有要求版本一致。
- **Alternatives considered**: 上游的 `.deb`（舊腳本；`stable/` 目錄只留幾個版本，固定的網址會失效）。

## R12. 遠端桌面與注音輸入的自動驗證（spec 留給 plan）

- **Decision**: 案例的 `logins` 增加 `via: rdp` 與選填的 `input`，格式見 [contracts/test-cases.md](./contracts/test-cases.md)。
  工具在本機以 Xvfb 開啟虛擬畫面執行 `xfreerdp3`，再以 `xdotool` 送出按鍵；輸入的結果由目標桌面上的 `zenity --entry` 收下，與預期文字比對。
- **連到目標的方式**: 本機只在 `127.0.0.1` 的隨機連接埠聽取，內容經由各層既有的命令通道轉送：VM 用 `ssh -W`，系統容器在目標內以 Bash 的 `/dev/tcp` 連到 3389。
  不必改變環境的網路設定，也不對外開放測試機器。實測在 Incus 容器內可用 `/dev/tcp` 完成 RDP 的第一次交握；完整轉送待確認。
- **密碼**: 以 `/args-from:stdin` 傳入。實測行程清單只看得到 `xfreerdp3 /args-from:stdin`。
- **環境**: `rdp` 只用於系統容器與 VM，因為一般容器沒有啟動 xrdp。實測在一般容器手動啟動時，26.04 的工作階段會立即結束，不適合當作驗證。
- **需要執行 Chromium 的項目只在 VM 驗證**: 實測在系統容器從選單項目開啟 Chrome 時，沙箱無法建立而結束。Chrome、VS Code、GitKraken、Lens、Postman 都屬於這一類。
- **Alternatives considered**: 以畫面截圖加文字辨識（需要新的依賴且結果不穩定）；只檢查連接埠（不能證明能登入與輸入）。

## R13. 等待網路恢復（spec 留給 plan）

- **Decision**: 一鍵基準之後，每 5 秒以 `curl` 讀取 `PROVISION_APT_MIRROR`，成功才繼續；時限沿用 `PROVISION_WAIT_TIMEOUT`，預設 600 秒，超過就停止並回報失敗。
- **Rationale**: 後面最先用到的就是套件庫；沿用既有的變數，呼叫端不必多認得一個。

## R14. 映像建置與金鑰

- **Decision**: 沒有服務管理程式時，移除這次安裝產生的 `/etc/ssl/private/ssl-cert-snakeoil.key`、對應的憑證與 `/etc/xrdp/rsakeys.ini`，
  並提供 `/usr/local/sbin/provision-desktop-keys`，在容器第一次啟動時產生。
- **Rationale**: 實測安裝 xrdp 與 `ssl-cert` 時就會產生這些私鑰，由公開映像啟動的容器會共用同一把，任何人都能解開連線。
  002 的 SC-005 要求映像中私鑰數量為 0；做法與它的 `provision-ssh-keys` 相同。
- 已存在的金鑰不更動。
- **讓 xrdp 讀得到 TLS 私鑰**（實作時加入）：把 `xrdp` 帳號加入 `ssl-cert` 群組，再重新啟動執行中的 xrdp。
  實測：22.04 與 24.04 的 xrdp 以 `xrdp` 帳號執行，不在這個群組時紀錄檔寫 `Cannot read private key file`，連線退回較弱的 RDP 加密；
  26.04 以 root 執行，原本就使用 TLS 1.3。
- **啟動的順序是先 `xrdp`、後 `xrdp-sesman`**（實作時決定）。實測：兩者都停止時先啟動 `xrdp-sesman`，`xrdp` 會停在啟動中，12 次都是如此；
  先啟動或只重新啟動 `xrdp` 時正常。

## 仍待確認的項目

| 項目 | 狀態 |
|---|---|
| 經由命令通道轉送完整的 RDP 連線（R12） | 已實測（T007）：系統容器的 `/dev/tcp` 與 VM 的 `ssh -W` 都能登入並輸入「你好」 |
| VM 內的遠端登入（R3、R12） | 已實測（T007）：24.04 的 XFCE 與 26.04 的 LXQt 都在 10 秒內進入桌面；登入後使用約 500 MB 記憶體。22.04 也在 T013、T014 通過 |
| 圖形提醒的顯示（R5） | 已實測（T007）：使用預設密碼登入時 `zenity --warning` 在執行，使用其他密碼時沒有 |
| 2 GB 記憶體是否足以開啟各個軟體（R3、R12） | 足夠（T013 到 T025）：九支桌面軟體在三個版本的 VM 都能從選單開啟並出現視窗，IntelliJ IDEA 也是，不必調高 VM 的記憶體 |
| 選單中隱藏的捷徑（R6） | 已實測（T013）：三個版本在 LXQt 工作階段以 `gtk-launch` 都找不到這四個捷徑，而套件的檔案存在 |
| GitKraken、Lens、Postman 在 22.04 與 26.04 的安裝，IntelliJ IDEA 的開啟（R9） | 已實測（T019 到 T022）：四個軟體在三個版本的三層環境都安裝成功，在 VM 都能從選單開啟 |

T007 的方式：在 22.04、24.04、26.04 的系統容器與 24.04、26.04 的 VM，以 `lib/desktop.sh` 安裝桌面，再由
`Session.login` 以 `rdp` 登入指定的使用者（輸入注音）與 `bigred`（預設密碼）。
26.04 VM 的 LXQt 第一次輸入時，送出確認後文字輸入視窗沒有結束。之後同一種環境再登入 11 次（其中 6 次讓主機的 CPU 滿載）都成功，
沒有重現，**原因沒有確認**。`rdp.py` 改為視窗沒有結束時每 5 秒重送一次確認，仍失敗時寫明視窗有沒有焦點，再發生時可以判斷；
這 11 次中的 8 次使用新的寫法，都沒有用到重送。

## 實作時的決定（桌面）

- **一鍵基準由腳本傳入**：`provision_desktop_baseline provision_run ubuntu/baseline.sh`。離線檢查與指紋只看腳本自己寫的 `provision_run`，
  寫在函式檔內時，一鍵基準改變後桌面的紀錄不會失效。
- **Mozilla 的重複來源在一鍵基準之前檢查**：新增 `provision_apt_source_check`，否則會在一鍵基準與桌面套件都裝好後才停止（R7 要求改動前停止）。
- **XFCE 的 Firefox 不在共同的套件清單內**：Ubuntu 有同名、版本較高的 snap 轉接套件，要先加入來源與 pin，並允許降版，所以由 `xfce.sh` 安裝。
- **LXQt 的圖示主題是 Adwaita**：由 GTK 3 帶入，三個版本都有，不必另裝套件。
- **XFCE 的桌布是單色背景**：設定依螢幕名稱分開，遠端桌面的名稱是 `rdp0`（實測）；單色不依賴各版本不同的圖檔。
- **桌面的案例以 `PROVISION_APT_MIRROR` 改用 `archive.ubuntu.com`**：預設的鏡像站速度不穩定（實測時約 1.3 MB/s，官方站約 8 MB/s），
  每個案例要下載數百 MB。預設的鏡像站已由 002 的 `baseline` 案例驗證，桌面腳本不另外處理它。
- **`custom` 案例把整組的版本改成實際發佈的 0.1.1**：安裝器才能由選單開啟並下載；標題與清單因此來自真正的發佈。

## 實作時的決定（勾選安裝器的案例與桌面軟體）

- **勾選安裝器的按鍵依 zenity 的版本分開**：實測 zenity 3（22.04）以方向鍵移動、空白鍵勾選；zenity 4（24.04、26.04）每一列都要用 Tab 移動，
  再以 Alt+O 確定。以 `xdotool windowclose` 關閉 zenity 4 會使它異常結束，所以案例用 Escape。
- **VS Code 的選單項目**：1.151 的套件是 `com.microsoft.VSCode.desktop`，沒有 `code.desktop`。
- **VS Code 的 `~/.config/crossnote/style.less` 不在判斷路徑內**：其他編輯器的 Markdown 預覽也會讀它，所以已存在時單獨略過；指定重設時另外警告再覆寫。
- **22.04 的 fontconfig 會在字型目錄寫入 `.uuid`**，比對字型是否被更動時排除它。
- **IntelliJ IDEA 視窗的類別是 `jetbrains-idea`**（實測三個版本），與選單項目的 `StartupWMClass` 相同。
- **GitKraken 的固定網址不接受 HEAD**（回 404），所以用不跟隨轉址的 GET 取得版本。
- **Postman 與 GitKraken 的相依套件**：不安裝建議套件，所以 Postman 的函式庫由腳本逐一列出；驗證以 `ldd` 確認三個版本都沒有缺少。
- **LibreOffice 的介面語言以視窗標題確認**：新文件是「無題 1」，開檔視窗是「開啟」（簡體中文是「打开」）。
- **Chrome 的原則經 DevTools 協定讀回**：由案例自己開分頁再換到 `chrome://policy`。實測在命令列指定這個網址時沒有出現分頁，
  而擴充功能會另開歡迎頁。同一個程式以帶旗標與不帶旗標各開一次自簽憑證的網站，確認擋下的原因是憑證（SC-004）。

## 最後的實測（T030）

以 `test --script` 分批執行 11 支腳本，三層與三個版本共 99 筆紀錄全部通過；001 到 004 的 400 筆紀錄仍然有效，沒有重測。
26.04 VM 的 LXQt 輸入這次也通過，先前那一次失敗的原因仍沒有確認。
