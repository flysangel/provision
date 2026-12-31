# Contract: Windows 實測案例的擴充

在 [006 的實測案例](../../006-windows-system-settings/contracts/test-cases.md) 上增加 `steps` 流程；`roundtrip` 與 `script` 的格式與判定不變。

## `steps`

```json
{
  "name": "two-users",
  "flow": "steps",
  "platforms": ["windows-10-22h2", "windows-11-24h2"],
  "steps": [
    {"run": "prepare"},
    {"connect": ["bigred", "alice"]},
    {"run": "check"},
    {"disconnect": true},
    {"run": "restore"},
    {"connect": ["bigred", "alice"], "expect": "not-together"}
  ]
}
```

依序執行，任一步失敗就停止並使案例失敗。`steps` 至少一步，每步恰有下列其中一個動作：

| 動作 | 內容 |
|---|---|
| `run` | 以 SYSTEM 執行 `cases/windows/<項目>.<案例>.<名稱>.ps1`，結束碼 MUST 是 0。名稱符合 `[a-z0-9][a-z0-9-]*`，不可是 `setup` 或 `change` |
| `reboot` | 值是 `true`；重開機並等代理程式回應，已有的連線先結束 |
| `connect` | 1 到 3 個帳號，由維護者的機器依序以遠端桌面登入並全部保持連線，間隔 5 秒；同一個帳號可列兩次 |
| `disconnect` | 值是 `true`；結束全部用戶端，並等 VM 內的遠端工作階段登出 |
| `ssh` | 一個帳號，以有終端機的 SSH 登入再離開 |

`run` 使用與 `script` 流程相同的環境變數。`steps` 案例不可使用 `setup`、`change`、`lose_record`、`via`。它的 `.ps1` 都列入指紋，沒有案例使用的檔案是錯誤。

### `connect` 的 `expect`

| 值 | 通過的條件 |
|---|---|
| `together`（預設） | 300 秒內，列出的每一筆都有各自的使用中工作階段，並一起持續 30 秒 |
| `not-together` | 登入後 90 秒內，列出的帳號不曾全部同時為使用中，且至少一個曾經登入成功 |
| `one-session` | 同一個帳號連線兩次，90 秒內不曾有兩個工作階段，且至少一個曾經登入成功 |

底層會自動登入本機桌面，沒有 TermWrap 的用戶端會因此詢問是否取代它。所以第一次 `connect` 之前，工具先登出本機桌面；
這不影響受測的設定。
工作階段一律經序列埠在 VM 內列舉，不以用戶端行程是否存在判定。300 秒的依據：Server 2025 安裝角色並重開機後，三個帳號第一次登入約需 2 到 3 分鐘；其他秒數是沒有量測依據的初始值。

### `ssh` 的 `expect`

`reminder` 或 `no-reminder`：輸出是否含預設密碼的提醒。金鑰由工具放入，只用於管理帳號。

### 測試密碼

工具每台 VM 產生隨機的 `PROVISION_TEST_PASSWORD`，經環境變數傳給 `run` 的腳本。`connect` 的帳號預設使用它；
寫成 `{"user": "bigred", "password": "default"}` 時使用公開預設值。其他值是錯誤，案例檔 MUST NOT 含密碼。

## `environment`

三種流程都可使用的選填欄位：名稱對應到字串的物件，工具執行受測腳本、前置與 `run` 腳本時一併帶入。
名稱 MUST 以 `PROVISION_` 開頭，且不可是 `PROVISION_*_PASSWORD` 或 `PROVISION_TEST_` 開頭。例如 `termwrap` 的 `roundtrip` 使用
`{"PROVISION_TERMWRAP_ACCEPT_RISK": "yes"}`。

## 失敗的原因

增加固定文字 `遠端桌面登入失敗`、`同時連線的結果不符`、`登入提醒不符`。`run` 失敗沿用 `前置狀態失敗`。

## 必要的案例

| 腳本 | 案例 | 流程 | 對應 |
|---|---|---|---|
| 五個新項目 | 乾淨的 VM、改成非預設值、記錄遺失、還原後改變再套用；只用於適用的系統 | `roundtrip` | FR-015、SC-003 |
| `accounts` | 公開預設密碼登入並提醒；使用者改密碼後不提醒，且重跑不變；改回預設值又提醒；SSH 互動登入 | `steps` | US1-1、US1-2、US1-9、SC-001、SC-004 |
| `accounts` | 帶入密碼、帶入等於預設值的密碼、既有帳號帶入新密碼 | `steps` | US1-7、US1-8、US1-10 |
| `accounts` | 兩個帳號，其中一個帶入密碼；沒有 `bigred`、`rbean`、`gbean` | `steps` | US1-3、US1-4、US1-11 |
| `accounts` | 清單格式、群組、多出的密碼變數、不符規則的密碼、公開預設值含帳號名稱；都沒有留下帳號，輸出不含密碼 | `script` | FR-001、FR-003、Edge |
| `accounts` | 套用前就有的帳號還原後保留；要刪除的帳號登入中、會失去最後一個管理帳號時都不刪除 | `steps` | US1-5、US1-6 |
| `accounts` | 判斷預設密碼時，失敗登入次數每次改密碼最多加 1；門檻是 3 時不增加 | `script` | FR-003 |
| `logon-settings` | 兩個帳號先後登入；改掉一項再登入；註冊後建立的帳號；還原後的新使用者 | `steps` | US2-1 到 US2-3、US2-5、US2-7、SC-002 |
| `logon-settings` | 只註冊一項；小程式以 SYSTEM 執行時拒絕 | `script` | US2-4、US2-6、Edge |
| `termwrap` | 沒有套用時不能同時連線；套用後兩個帳號同時連線；再次套用標明略過且連線不中斷；還原後不能同時連線，`termsrv.dll` 不變 | `steps` | US3-2、US3-8、US3-9、SC-005 |
| `termwrap` | 沒有確認風險、下載失敗、校驗碼不符；系統與檔案不變 | `script` | US3-3、US3-5、SC-006 |
| `termwrap` | 模擬不支援的內部版本、模擬檔案被移除；回到套用前的狀態，之後仍可遠端登入 | `steps` | US3-6、US3-7、SC-007 |
| `termwrap` | 在遠端桌面工作階段內安裝與還原；安裝後刪除 DLL 再還原 | `steps` | Edge |
| `termwrap` | Server 在改動前拒絕並指向 `rds-host` | `script` | US3-10、FR-017 |
| `rds-host` | 重開機後三個帳號同時連線；沒有授權伺服器時提醒 | `steps` | US3-11、US3-13、SC-005 |
| `rds-host` | 帶入授權設定後讀回相同且不提醒；允許與不允許多個工作階段 | `steps` | US3-12、US3-14 |
| `rds-host` | 不正確或不完整的授權設定 | `script` | US3-15 |
| `rds-host` | 套用前就有角色，還原後保留 | `steps` | US3-16 |
| `rds-host` | 用戶端在改動前拒絕並指向 `termwrap` | `script` | US3-17、FR-017 |
| `hide-shutdown` | 以遠端桌面登入後讀回政策；畫面由人工確認 | `steps` | US4-1、US4-2 |
| `remote-desktop-status` | 沒有安裝、已安裝、檔案遺失；前後狀態不變 | `script` | US3-18 |
| `provision` | 預設旗標不執行 `termwrap` 與 `rds-host`；提醒在整趟輸出的最後，其他項目失敗時也一樣 | `script` | US1-12、US3-1、FR-003、FR-016 |
| `menu` | 依系統列出新項目；產生的網頁含風險與確認方塊 | `script` | US3-4 |

`rds-host` 的 `roundtrip` 依檔頭重開機。`remote-desktop-status` 在兩種系統各有對應的案例。

模擬的案例以 `simulated-` 開頭，說明 MUST 寫明不是真正的不支援版本或防毒攔截。

## 由人確認一次

四個系統各一次，結果寫回 [research.md](../research.md)：登入提醒的視窗、工作列沒有縮圖、開始功能表與 Ctrl+Alt+Del 畫面沒有電源選項；
用戶端另確認 Defender 預設開啟時的安裝結果，Server 另確認登入後沒有預期外的授權提示；選單中確認與不確認風險的操作。
