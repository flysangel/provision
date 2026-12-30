# Quickstart: 驗證 Ubuntu 桌面

實作完成後依序執行。指令都從專案根目錄執行。約定見 [contracts/scripts.md](./contracts/scripts.md) 與 [contracts/test-cases.md](./contracts/test-cases.md)。

## 前置

與 [002 的 quickstart](../002-linux-system-settings/quickstart.md) 相同，另外需要遠端桌面的用戶端：

```sh
sudo apt-get install --no-install-recommends freerdp3-x11
uv run python -m tools doctor
```

預期：`doctor` 沒有提示缺少 `xfreerdp3`、`Xvfb` 或 `xdotool`。

## 1. 不需容器或 VM 的檢查

三個指令互不相依，可以同時執行：

```sh
uv run python -m unittest discover -s tests -t .
uv run python -m tools check
uv run python -m tools selftest
```

預期：全部以 0 結束。單元測試涵蓋：

- 三份確定的清單與 spec 逐項相同。
- 使用者名稱、密碼與其他帶入值的檢查；停止前沒有改動系統。
- 四把金鑰的指紋不符或多一把主金鑰時停止。
- 已有設定的使用者不變、重設、VS Code 中途失敗後繼續。
- 安裝器以替身的 `zenity` 與 `sudo` 執行：清單沒有示範腳本、中間一項失敗時後面仍執行、三種結果與結束碼、沒有 sudo 權限、無法連網。
- 案例檔的 `rdp` 規則；密碼不在用戶端的命令列。
- 001 到 004 的紀錄仍是有效的通過紀錄。

## 2. 單支腳本的實測

三層互不影響，可以同時執行；一次的 VM 數量依本機記憶體決定。

```sh
uv run python -m tools test container --script ubuntu/lxqt.sh --script ubuntu/chrome.sh
uv run python -m tools test system-container --script ubuntu/lxqt.sh --timeout 1800
uv run python -m tools test vm --script ubuntu/lxqt.sh --timeout 3600
```

預期：每個案例與每個系統版本各有一行「通過」，結束碼為 0。

## 3. 案例與驗收情境

每支腳本的案例 MUST 至少涵蓋下表。「兩層」是系統容器與 VM。

| 腳本 | 環境 | 案例 | 對應 |
|---|---|---|---|
| 全部 | 三層 | 全新安裝；第二次標明「略過」且狀態不變 | SC-002 |
| 兩種桌面 | 兩層 | 帶入隨機密碼，重開機後以遠端桌面登入，輸入「你好」，字型是繁體中文 | US1-1、US1-2、SC-001 |
| 兩種桌面 | 兩層 | 不帶密碼：結尾、console、SSH 與圖形桌面都提醒；改掉後以遠端桌面登入不再提醒 | US1-3、US1-6 |
| 兩種桌面 | 容器 | 已有使用者時不帶密碼（不變）與帶入密碼（更新）；帶入等於預設值的密碼（提醒） | US1-4、US1-5、US1-7 |
| 兩種桌面 | 兩層 | 指定其他使用者：可使用 sudo，兩個帳號的密碼分別有效 | FR-004 |
| 兩種桌面 | 容器 | 名稱是 `root` 或 `daemon`（預期失敗）；沒有改動 | Edge |
| 兩種桌面 | 容器 | 服務標明「略過」；映像沒有私鑰；同一映像的兩個容器產生的金鑰不同 | US1-8 |
| 兩種桌面 | 容器 | 使用者已有設定：不變；指定重設：換成預設 | US3-9、US3-4 |
| `lxqt` | 兩層 | 四個捷徑沒有出現，安裝器可從選單開啟，標題有版本 | US2-1、FR-010 |
| `lxqt` | 系統容器 | 以本機的假發佈測試指定版本與自動選；勾選三項且第二項失敗 | US2-1 到 US2-3 |
| `xfce` | 兩層 | Firefox 的來源是 Mozilla，可從選單開啟 | FR-003 |
| `chrome` | VM | 原則逐項讀回；預設時自簽憑證的網站被擋下 | US3-5、US3-7、SC-004 |
| `chrome` | 容器 | 指定忽略憑證錯誤：有旗標與警告；再不指定重跑：旗標消失 | US3-6 |
| `chrome`、`vscode` | 容器 | 一個已有設定與一個新使用者；重跑；指定重設 | US3-2 到 US3-4 |
| `vscode` | 三層 | 擴充功能逐項確認；字型可用 | US3-7 |
| `chrome`、`vscode`、`lens` | 容器 | 固定的指紋被改掉（預期失敗）；來源不變 | 原則 IX |
| `intellij-idea`、`vscode` | 容器 | 已有別的版本：更換並寫明，沒有備份；校驗碼不符（預期失敗）：原有的不變 | US3-10、US3-11 |
| `libreoffice` | 兩層 | 以遠端桌面開啟，介面是 zh-TW；說明套件已安裝 | US3-8 |
| 全部桌面軟體 | VM | 由選單項目開啟後出現視窗 | US3-1、SC-005 |

## 4. 需要人看的檢查

以自己的遠端桌面用戶端登入一台 VM，確認：中文顯示正常、Ctrl+Space 切換注音、選單沒有隱藏的捷徑、安裝器的視窗可以閱讀與操作。

## 5. 全部實測與發佈核對

```sh
uv run python -m tools verify --timeout 3600
uv run python -m tools affected
```

預期：五個步驟全部通過並更新 `records/`；`affected` 列出 005 的 11 支腳本。`docs/download-exceptions.md` 列出
[data-model 的例外清單](./data-model.md#例外清單)（US3-12）。
