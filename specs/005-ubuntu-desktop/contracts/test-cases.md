# Contract: 遠端桌面登入的案例

使用者：撰寫桌面腳本的維護者。擴充 [002 的 test-cases](../../002-linux-system-settings/contracts/test-cases.md) 的 `logins`；
其他欄位、流程、判定、指紋與紀錄都不變。沒有使用 `rdp` 的案例，行為 MUST 與之前相同。

## 欄位

```json
{
  "name": "rdp",
  "user": "bigred",
  "via": "rdp",
  "password": "PROVISION_RDP_PASSWORD",
  "commands": ["fc-match sans", "locale"],
  "input": ["ctrl+space", "s", "u", "3", "c", "l", "3", "Return"]
}
```

| 欄位 | 使用 `rdp` 時的規則 |
|---|---|
| `password` | 必填；寫法與 `console` 相同 |
| `commands` | 登入後以該使用者的身分與桌面工作階段的環境逐一執行；啟動的程式可留在背景，到登出為止 |
| `input` | 選填，只能用於 `rdp`；`xdotool` 的按鍵名稱，每個符合 `[A-Za-z0-9_+]+`，至少一個 |

- 案例的 `environments` MUST NOT 包含 `container`。
- 不合規則時由離線檢查的 `cases` 規則回報。

## 流程

1. 在本機開啟一個虛擬畫面，並在 `127.0.0.1` 的隨機連接埠轉送到目標的 3389。
2. 以 `xfreerdp3` 登入。使用者名稱與密碼由標準輸入傳入，MUST NOT 出現在命令列。
3. 等到該使用者的桌面主程式（`lxqt-session` 或 `xfce4-session`）與 `fcitx5` 都在執行；超過時限視為登入失敗。
4. 執行 `commands`。
5. 有 `input` 時，在桌面開啟一個文字輸入視窗，逐一送出按鍵，最後由工具送出確認。
6. 結束該使用者的工作階段，關閉用戶端、虛擬畫面與轉送；失敗時也一樣。

輸出寫入 `login-<name>.txt`：`commands` 的輸出，以及有 `input` 時的一行 `input: <收到的文字>`。預期的文字由驗證腳本比對。
`commands` 的結束碼不影響結果，與既有的登入相同。

預設密碼的提醒視窗會搶走焦點，所以有 `input` 的案例 MUST 使用非預設的密碼。

## 本機的工具

`xfreerdp3`（套件 `freerdp3-x11`）、`Xvfb`、`xdotool`。`doctor` 缺少時只提示。
只有使用 `rdp` 的案例需要它們；缺少時該環境與系統版本的結果是「缺少實測工具」，其他腳本不受影響。
