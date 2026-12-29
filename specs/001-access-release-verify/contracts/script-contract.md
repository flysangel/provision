# Contract: 腳本與驗證腳本

使用者：撰寫 002 到 005 腳本的維護者。離線檢查與實測都依這份約定。

## 腳本

```bash
#!/usr/bin/env bash
# provision:summary 示範：串接 demo-base 並寫入一個檔案
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
```

- 前六行的順序固定；`image-build` 可省略，省略時為 `no`。
- `set -euo pipefail` MUST 在載入 `lib/common.sh` 之前。
- 腳本 MUST 自己補齊前置，重複執行 MUST 得到相同結果。
- 回報成功前 MUST 讀回實際狀態；沒有做事時 MUST 印出「略過」與原因。

## `lib/common.sh` 提供的函式

| 函式 | 用途 |
|---|---|
| `provision_run <發行版>/<名稱>.sh [參數...]` | 以同一個版本執行另一支腳本；路徑 MUST 是字面值 |
| `provision_require_root` | 不是 root 就停止 |
| `provision_ok <訊息>` | 印出 `成功：<訊息>` |
| `provision_skip <訊息>` | 印出 `略過：<訊息>`，不結束腳本 |
| `provision_die <訊息>` | 在 stderr 印出 `錯誤：<訊息>` 並以 1 結束 |

載入時若發現不是由入口啟動，會改由同一組腳本內的 `run.sh` 重新執行該腳本。

## 驗證腳本

- 檔名是 `<名稱>.verify.sh`，MUST 設定 `set -euo pipefail`，MUST NOT 載入 `lib/common.sh`，也 MUST NOT 改動系統。
- 以 root 執行。環境變數 `PROVISION_TEST_ENVIRONMENT` 是目前的環境，`PROVISION_TEST_PLATFORM` 是系統版本。
- 狀態正確時以 0 結束，否則以非 0 結束並在 stderr 說明。
- MUST 在 stdout 輸出至少一行 `state: <名稱>=<值>`。兩次驗證的這些行 MUST 完全相同，所以 MUST NOT 放入時間或 PID 等必然改變的值。

## 離線檢查的規則

| 代號 | 規則 |
|---|---|
| `syntax` | `bash -n` 通過；`run.sh` 另外通過 `sh -n` |
| `lint` | ShellCheck 通過 |
| `format` | `shfmt -i 2` 沒有差異 |
| `extension` | `linux/` 下的腳本副檔名為 `.sh` |
| `strict-mode` | 有 `set -euo pipefail`，且位置正確 |
| `declaration` | 檔頭完整且值有效 |
| `image-build` | 供映像建置使用時有宣告 `container` |
| `verify-missing` | 有成對的驗證腳本；驗證腳本也有對應的腳本 |
| `call` | 串接路徑是字面值、目標存在、同一發行版、沒有循環 |
| `platforms` | `run.sh` 與 `tools/platforms.json` 的系統版本一致 |
| `index` | 索引與 `docs/scripts.md` 是最新的 |

每個問題輸出一行：`<檔案>: <代號>: <原因>`。
