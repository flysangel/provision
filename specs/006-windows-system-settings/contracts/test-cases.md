# Contract: Windows 的實測案例

使用者：撰寫案例的維護者與 `tools test windows-vm`。

## 案例檔

`cases/windows/<名稱>.json`，UTF-8、LF：

```json
{
  "schema": 1,
  "cases": [
    {"name": "clean", "flow": "roundtrip", "change": true},
    {"name": "changed", "flow": "roundtrip", "setup": true},
    {"name": "record-lost", "flow": "roundtrip", "lose_record": true}
  ]
}
```

| 欄位 | 規則 |
|---|---|
| `name` | 必填，檔案內不重複，符合 `[a-z0-9][a-z0-9-]*` |
| `flow` | 必填：`roundtrip` 或 `script` |
| `setup` | 選填；`true` 時先執行 `cases/windows/<名稱>.<案例>.setup.ps1` |
| `change` | 選填，只用於 `roundtrip`；`true` 時在流程最後執行 `cases/windows/<名稱>.<案例>.change.ps1`，再套用並還原一次 |
| `lose_record` | 選填，只用於 `roundtrip`；還原前刪除記錄檔 |
| `platforms` | 選填；省略為全部系統 |
| `via` | 選填：`serial`（預設，SYSTEM）、`ssh` 或 `desktop`（已登入的互動工作階段）；只決定受測腳本由誰啟動；`script` 流程是由誰啟動前置腳本。使用 `ssh` 時，工具先經序列埠確認 `sshd` 可以登入，沒有時以 Windows 內建的能力安裝並啟動，所以不能用來驗證 `openssh` 的安裝 |

每個設定項目在每個系統 MUST 至少有一個適用的 `roundtrip` 案例。不認得的欄位是錯誤。

## `roundtrip`

每個案例使用全新的 VM。狀態一律由 `<名稱>.verify.ps1` 經序列埠讀回，`via` 不影響讀回。

1. 執行前置腳本，讀回狀態 A。
2. 還原一次：MUST 標明「略過」，狀態仍為 A。
3. 套用，需要時重開機，以 `-Expect applied` 讀回狀態 B。
4. 再套用，需要時重開機，狀態 MUST 仍為 B。
5. 依 `lose_record` 刪除記錄。
6. 還原，需要時重開機，狀態 MUST 等於 A。
7. 再還原：MUST 標明「略過」，狀態仍為 A。
8. 有 `change` 時：執行它並讀回狀態 C；套用後以 `-Expect applied` 確認；還原後狀態 MUST 等於 C。需要時重開機（US2-6）。

「需要時」依檔頭的 `reboot`。任一步失敗、逾時或沒有 `state` 行，案例就失敗。

## `script`

由前置腳本的同名檔案 `cases/windows/<名稱>.<案例>.setup.ps1` 完成整個情境並自行判斷，以結束碼 0 表示通過。
用於整批、選單、版本、拒絕條件等不符合固定流程的情境；`setup` MUST 為 `true`。需要重開機的情境 MUST 使用 `roundtrip`。
假的發佈站台由維護者機器上的工具提供，VM 以 `PROVISION_RELEASE_URL` 與 `PROVISION_RAW_URL` 取用。站台有兩個已發佈版本：最新的 `0.0.2` 與送進 VM 的內容相同；
`0.0.1` 的每支 `.ps1` 結尾多一行註解 `# 0.0.1`。`PROVISION_TEST_NO_LATEST_URL` 是同一個站台，但無法得知最新版。
理由：能分辨執行的是哪一版，又不需要真正的發佈版。

## 結果

該腳本在該系統的全部案例都通過，紀錄才是 `pass`。失敗的原因使用固定文字，不含腳本輸出。
在 001 的原因之外增加：`還原失敗`、`還原後狀態不同`、`沒有套用卻未略過`、`遠端連線檢查失敗`、`底層過期`。

## 必要的案例

| 腳本 | 案例 | 對應 |
|---|---|---|
| 全部設定項目 | 乾淨的 VM；套用前改成非預設值（`7zip` 除外，見下一列）；記錄遺失 | US1-1 到 US1-3、US2-2、US2-4、US2-5、SC-001、SC-002 |
| 全部設定項目 | 還原後改成別的值，再套用並還原（`change`；`7zip` 改成先安裝別的來源的版本，以 `script` 驗證再套用時略過） | US2-6 |
| `7zip` | 原本有別的來源的版本；本專案裝的是舊版；校驗碼不符 | US1-9、US1-10、US2-3、Edge |
| `system-tweaks` | 不支援休眠；pagefile 是自動管理、多行兩種 | FR-008、FR-016、Edge |
| `tls` | 下載失敗與校驗碼不符時設定不變 | FR-010、Edge |
| `ipv6` | 兩張網卡，其中一張原本就停用 | US2-1 |
| `openssh` | 重開機後由維護者的機器登入；經 SSH 還原；原本就已安裝；WSUS 不提供 | US1-8、US2-3、Edge |
| `power` | 原本啟用別的計劃 | FR-013、FR-016 |
| `windows-update` | 原本有 WSUS 設定；重開機後仍有效 | US1-11、FR-016 |
| `provision` | 指定舊版、自動選、版本不存在、無法得知最新版；下載整包與舊複本 | US1-5 到 US1-7、US3-5 到 US3-10 |
| `provision` | 旗標關閉一項並讓另一項失敗，分別套用、還原與 `-Only`；全部旗標開啟時的順序 | US3-1、US3-2、US3-11、US3-12 |
| `provision` | 不支援的版次與沒有權限時，在改動前拒絕（在用完即丟的 VM 內改變 `EditionID` 登錄值，並以一般使用者執行） | US1-4、Edge |
| `menu` | 互動工作階段開啟並立即結束；SSH 工作階段說明原因 | US3-3、US3-4 |
