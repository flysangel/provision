# Contract: 實測案例的擴充

使用者：撰寫 003 腳本的維護者。格式、流程與判定都沿用 [002 的 test-cases](../../002-linux-system-settings/contracts/test-cases.md)，
這裡只增加一個欄位。

| 欄位 | 必填 | 規則 |
|---|---|---|
| `nesting` | 否 | `true` 時以允許巢狀容器的設定建立系統容器；預設 `false`。`environments` MUST 只有 `system-container` |

```json
{
  "name": "nested",
  "environments": ["system-container"],
  "nesting": true
}
```

- `true` 對應 Incus 的 `security.nesting=true`。值不是布林，或環境不只系統容器時，由離線檢查的 `cases` 規則回報。
- 沒有這個欄位時，建立環境的命令 MUST 與增加前完全相同，所以 002 的紀錄維持有效。
- 內容指紋的算法與紀錄的欄位不變。是否允許巢狀寫在案例檔，而案例檔已納入指紋。

## 003 案例的寫法

- **執行容器**：只在 `vm`。以 `logins` 的 `commands` 執行，驗證腳本讀取 `PROVISION_TEST_OUTPUT` 的 `login-<name>.txt`；
  驗證腳本自己 MUST NOT 啟動容器或下載映像。
- **校驗碼不符、缺少版本、預設次版本不同**：前置腳本修改 `$PROVISION_TEST_SET/lib/` 內的那一份。MUST NOT 修改 repo 內的檔案。
- **期望的工具版本**：驗證腳本把 `$PROVISION_TEST_SET/lib/tools.sh` 當成文字讀取，MUST NOT 載入它，也 MUST NOT 另寫一份版本。
- **`state:` 行**：放版本、設定檔的雜湊與服務是否啟用；MUST NOT 放 kubelet 是否執行中，因為加入叢集前會反覆改變。
