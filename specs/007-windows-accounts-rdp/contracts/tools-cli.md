# Contract: 維護工具的擴充

在 [006 的維護工具](../../006-windows-system-settings/contracts/tools-cli.md) 上增加下列內容。沒有新的命令；沒有提到的行為不變。

## `embed`

另外把 `windows/lib/remote-desktop.ps1` 寫入有 `# provision:remote-desktop` 標記的腳本。沒有標記的腳本不變。

## `check`

| 代號 | 改變 |
|---|---|
| `windows-common` | 第二個區段與它的原稿逐位元組相同；四支必須有的腳本都有，其他腳本都沒有 |
| `windows-items` | 接受 12 個項目與 3 個入口（`provision`、`menu`、`remote-desktop-status`）。`termwrap` 與 `rds-host` 的旗標 MUST 是 `false`，其他 MUST 是 `true` |
| `windows-items` | `termwrap` 只列出用戶端系統，`rds-host` 只列出 Server；`accounts`、`termwrap`、`rds-host` 依序排列 |
| `windows-forbidden` | 腳本不得含寬限期的機碼路徑 `RCM\GracePeriod`、Defender 的設定命令（`Set-MpPreference`、`Add-MpPreference`），也不得含 `takeown` |
| `cases` | `steps` 與 `environment` 的格式；項目適用的系統至少一個 `roundtrip`，不適用的系統至少一個 `script` |

檢查只比對文字，MUST NOT 宣稱已證明腳本沒有繞過授權或更動防毒。

## `test windows-vm`

- 執行 `steps` 流程，見 [test-cases.md](./test-cases.md)。含有 `connect` 的案例需要 `xfreerdp3` 與 `Xvfb`；缺少時該腳本的結果是失敗。
- 每台 VM 多轉送一個只聽 `127.0.0.1` 的隨機埠到 3389。
- 每台 VM 隨機產生測試密碼。密碼 MUST NOT 出現在命令列、輸出、紀錄或錯誤訊息；詳情印出前先遮蔽。

## `doctor`、`release`、`index`

- `doctor` 缺少遠端桌面用戶端時，說明它也用於 Windows 的實測。
- 發佈的附件自動包含新的腳本，不含 `windows/lib/`。Release 說明不變。
- `docs/scripts.md` 的 Windows 一節依 `menu.json` 列出每個項目適用的系統；入口列出全部系統。
