# Data Model: Ubuntu 桌面環境與桌面軟體

沒有資料庫；全部是目標機器上的檔案與 repo 內的檔案。決定的理由見 [research.md](./research.md)。

## 帶入的值

都是環境變數。空字串視為沒有指定，密碼除外。不合規則時在改動系統之前停止。

| 變數 | 用於 | 預設 | 規則 |
|---|---|---|---|
| `PROVISION_RDP_USER` | `lxqt`、`xfce` | `bigred` | 符合 `[a-z_][a-z0-9_-]{0,31}`；不是 `root`；已存在時 UID 為 1000 到 59999 |
| `PROVISION_RDP_PASSWORD` | `lxqt`、`xfce` | 新帳號使用公開預設值 | 不得為空或含換行；名稱是 `bigred` 時不得與 `PROVISION_BIGRED_PASSWORD` 不同 |
| `PROVISION_RESET_SETTINGS` | `lxqt`、`xfce`、`chrome`、`vscode` | 不重設 | 只接受 `yes` |
| `PROVISION_CHROME_IGNORE_CERT_ERRORS` | `chrome` | 維持憑證檢查 | 只接受 `yes` |

`lxqt` 與 `xfce` 另外接受一鍵基準的全部變數，見 [002 的 data-model](../002-linux-system-settings/data-model.md#帶入的值)。

## 確定的清單

與 [spec](./spec.md#確定的清單) 完全相同；增減要先修改規格。

| 清單 | 項目 |
|---|---|
| 隱藏的捷徑 | `qterminal-drop`、`vim`、`debian-uxterm`、`debian-xterm` |
| Chrome 原則 | `DefaultBrowserSettingEnabled: true`、`MetricsReportingEnabled: false`、`PromotionsEnabled: false`、`HideWebStoreIcon: true`、`ExtensionInstallForcelist` |
| Chrome 擴充功能 | `bgnkhhnnamicmpeenaelnjfhikgbkllg` |
| VS Code 擴充功能 | `MS-CEINTL.vscode-language-pack-zh-hant`、`foxundermoon.shell-format`、`DavidAnson.vscode-markdownlint`、`shd101wyy.markdown-preview-enhanced`、`redhat.vscode-yaml`、`exiasr.hadolint` |

## 桌面套件

| 類別 | 套件 |
|---|---|
| 共同 | `xrdp`、`xorgxrdp`、`xserver-xorg-core`、`dbus-x11`、`dbus-user-session`、`fonts-noto-cjk`、`language-pack-zh-hant`、`zenity` |
| 輸入法 | `fcitx5`、`fcitx5-chewing`、`fcitx5-config-qt`、`fcitx5-frontend-gtk3`、`fcitx5-frontend-gtk4`、`fcitx5-frontend-qt5`；24.04 與 26.04 另加 `fcitx5-frontend-qt6` |
| LXQt | `lxqt-core`、`lxqt-policykit`、`lxqt-theme-debian`、`openbox`、`qterminal` |
| XFCE | `xfce4`、`xfce4-terminal`、`mousepad`；Mozilla 的 `firefox`、`firefox-l10n-zh-tw` |

## 執行環境

| 步驟 | `none` | `system-container`、`vm`、`physical` |
|---|---|---|
| 套件、設定檔、使用者 | 做 | 做 |
| 啟動 `xrdp` 與 `xrdp-sesman` | 略過 | 做 |
| TLS 與 RSA 金鑰 | 移除這次產生的 | 保留；缺少時產生 |

一鍵基準的步驟依 002。桌面軟體在各環境的步驟都相同。

## 遠端桌面使用者

| 主機狀態 | 帶入密碼 | 沒有帶入 |
|---|---|---|
| 帳號不存在 | 建立並使用帶入的值 | 建立並使用公開預設值 |
| 帳號已存在 | 更新為帶入的值 | 密碼不變 |

- 兩種情況都 MUST 屬於 `sudo` 群組。
- 目前的密碼等於公開預設值時提醒，不論來源；改掉之後下一次登入就不再提醒。

## 第三方套件庫

唯一的定義在 `lib/apt-source.sh`，每個一行。來源檔是 `/etc/apt/sources.list.d/provision-<名稱>.list`，金鑰是 `/etc/apt/keyrings/provision-<名稱>.asc`。

| 名稱 | 來源 | 金鑰 | 主金鑰指紋 |
|---|---|---|---|
| mozilla | `https://packages.mozilla.org/apt mozilla main` | `https://packages.mozilla.org/apt/repo-signing-key.gpg` | `35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3` |
| google-chrome | `https://dl.google.com/linux/chrome/deb/ stable main` | `https://dl.google.com/linux/linux_signing_key.pub` | `EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796` |
| vscode | `https://packages.microsoft.com/repos/code stable main` | `https://packages.microsoft.com/keys/microsoft.asc` | `BC528686B50D79E339D3721CEB3E94ADBE1229CF` |
| lens | `https://downloads.k8slens.dev/apt/debian stable main` | `https://downloads.k8slens.dev/keys/gpg` | `958F4ED752DE9C0FE68C177A666A7D882011D3CE` |

- 金鑰檔 MUST 剛好含一把主金鑰且指紋相同，才可放入系統。
- 其他來源檔已有同一個套件庫時停止，不改動系統；Chrome 另外檢查 `https://dl.google.com/linux/chrome-stable/deb/`。

## 固定版本的軟體

唯一的定義在 `lib/desktop-apps.sh`，格式與 004 相同：`<名稱>|<版本>|<SHA-256>|<網址>`。呼叫端不能覆寫。

| 名稱 | 版本 | 下載網址 | SHA-256 | 安裝位置 |
|---|---|---|---|---|
| intellij-idea | 2026.3.2 | `https://github.com/JetBrains/intellij-community/releases/download/idea%2F2026.3.2/idea-2026.3.2.tar.gz` | `e30fbeb02124debc3018b68ab1b272943e8ccbd48e5ac466d0bfefca190717b5` | `/opt/intellij-idea/` |
| lxgw-wenkai-tc | 1.530 | `https://github.com/lxgw/LxgwWenkaiTC/releases/download/v1.530/lxgw-wenkai-tc-v1.530.tar.gz` | `a260a92bd11f4d066facda4f94654f59b8027874cf10a2d168c7795d6d34bb99` | `/usr/local/share/fonts/lxgw-wenkai-tc/` |

第一個是下載後量測的值，與 GitHub 列出的 digest 相同；第二個取自 GitHub 列出的 digest，實作時 MUST 自行量測確認。

```text
沒有 ───────── 下載、比對、安裝 ─────→ 目標版本 ── 重跑 ─→ 略過
別的版本 ───── 下載、比對、取代 ─────→ 目標版本（寫明原本的版本，沒有備份）
任何狀態 ───── 下載失敗或校驗碼不符 ─→ 維持原狀，回報失敗
```

IntelliJ IDEA 的目前版本讀 `product-info.json`；字型的版本寫在安裝目錄的 `VERSION`。

## 例外清單

實作時加入 `docs/download-exceptions.md`：

| 軟體 | 理由 | 補償措施 |
|---|---|---|
| Google Chrome | 上游的套件庫只提供最新版 | 套件庫簽章；金鑰比對指紋；輸出寫明版本 |
| Lens | 同上 | 同上 |
| GitKraken | 上游只公布最新版的下載網址，沒有校驗碼 | HTTPS；安裝前確認套件名稱與版本；輸出寫明版本 |
| Postman | 同上 | HTTPS；安裝前確認 `package.json` 的名稱與版本；輸出寫明版本 |
| Chrome 擴充功能 | 由 Chrome 從商店安裝並自動更新，無法固定 | 清單由規格確定 |
| VS Code 擴充功能 | 由 VS Code 從商店安裝並自動更新，無法固定 | 清單由規格確定；輸出寫明安裝的版本 |

VS Code 與 Firefox 的套件庫保留多個版本，由簽章保證，不屬於例外。

## 使用者的預設設定

對象是家目錄在 `/home`、UID 為 1000 到 59999 的使用者，以該使用者的身分寫入。每一組各自判斷：

| 組 | 已有設定的判斷 | 預設設定 |
|---|---|---|
| LXQt | `~/.config/lxqt` 存在 | `session.conf`（`window_manager=openbox`）、`lxqt.conf`（圖示與字型）、`panel.conf`（面板項目）、`~/.config/pcmanfm-qt/lxqt/settings.conf`（終端機是 qterminal） |
| XFCE | `~/.config/xfce4` 存在 | `helpers.rc`（瀏覽器 Firefox、終端機 xfce4-terminal）、終端機的字型與工作目錄、桌布 |
| 輸入法 | `~/.config/fcitx5` 存在 | `profile`：英文鍵盤與注音，以 Ctrl+Space 切換 |
| Chrome | `~/.config/google-chrome` 存在 | `First Run` |
| VS Code | `~/.config/Code` 或 `~/.vscode` 存在，且沒有未完成的標記 | `settings.json`、`argv.json`（zh-tw）、`~/.config/crossnote/style.less`，以及擴充功能 |

```text
沒有設定 ─────────────→ 放入預設設定
已有設定 ─────────────→ 略過，不更動
已有設定，指定重設 ───→ 移除該組的內容，放入預設設定
指定重設，軟體執行中 ─→ 停止，不更動
```

- 重設 Chrome 會刪除書籤等全部內容，重設 VS Code 會刪除該使用者全部的擴充功能與設定；執行前 MUST 印出警告。
- VS Code 的設定 MUST 包含 `redhat.telemetry.enabled: false`，以及使用 LXGW WenKai Mono TC 的編輯器與預覽字型。

## 勾選安裝器

| 項目 | 內容 |
|---|---|
| 版本 | `/etc/provision/installer-version`；空檔表示每次開啟時使用最新的已發佈版本 |
| 清單 | 下載的整組內的 `ubuntu/index.tsv`，去除名稱以 `demo-` 開頭的項目 |
| 紀錄 | `~/.cache/provision-installer/last.log`，只保留最近一次 |

```text
開啟 → 確認 sudo → 下載整組 → 列出並勾選 → 逐項執行 → 結果清單
         │ 沒有權限      │ 失敗          │ 取消
         └ 說明並結束(1)  └ 說明並結束(1)  └ 結束(0)
```

| 一項的結果 | 條件 | 原因 |
|---|---|---|
| 失敗 | 結束碼不是 0 | 最後一行 `錯誤：`；沒有時寫結束碼 |
| 成功 | 結束碼 0，有 `成功：` | 無 |
| 略過 | 結束碼 0，沒有 `成功：` | 最後一行 `略過：` |

有任何一項失敗時，整體的結束碼是 1。

## 目標機器上的檔案

| 檔案 | 由誰寫入 | 用途 |
|---|---|---|
| `/etc/X11/Xsession.d/21provision-desktop` | 桌面 | 遠端桌面的語系與輸入法變數 |
| `/etc/xdg/autostart/provision-fcitx5.desktop`、`provision-password.desktop` | 桌面 | 啟動輸入法、圖形提醒 |
| `/usr/local/bin/provision-password-dialog` | 桌面 | 圖形提醒的程式 |
| `/usr/local/sbin/provision-rdp-password-check`、`/etc/sudoers.d/90-provision-rdp-password-check`、`/etc/profile.d/provision-rdp-password.sh` | 桌面，使用者不是 `bigred` 時 | 判斷與提醒預設密碼 |
| `/usr/local/sbin/provision-desktop-keys` | 桌面 | 產生缺少的 TLS 與 RSA 金鑰 |
| `/usr/local/bin/provision-installer`、`/etc/provision/installer-version` | `lxqt` | 勾選安裝器 |
| `/usr/local/share/applications/provision-installer.desktop` 與四個隱藏的捷徑 | `lxqt` | 選單 |
| `/etc/apt/preferences.d/provision-mozilla` | `xfce` | `firefox` 只取自 Mozilla |
| `/etc/default/google-chrome` | `chrome` | 不讓套件自行加入來源 |
| `/etc/opt/chrome/policies/managed/provision.json` | `chrome` | 受管原則 |
| `/usr/local/share/applications/google-chrome.desktop`、`com.google.Chrome.desktop` | `chrome`，指定忽略憑證錯誤時 | 帶旗標的選單項目 |
| `/opt/intellij-idea/`、`/opt/postman/`，以及 `/usr/local/share/applications/` 的 `intellij-idea.desktop`、`postman.desktop` | 各自的腳本 | 軟體與選單項目 |
