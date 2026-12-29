# Contract: Linux 與 Windows 共用的規則與測試案例

使用者：本功能的 Linux 實作，以及 `specs/006-windows-system-settings` 的 PowerShell 實作。
兩邊的測試 MUST 讀取同一份檔案並執行全部案例；MUST NOT 各自複製或略過案例。

檔案為 UTF-8（無 BOM）的 JSON，頂層是 `{"schema": 1, "cases": [...]}`。每個案例都有唯一的 `name`。

## 版本規則：`tests/cases/version-rules.json`

1. 有指定且不是空字串時使用它；可帶 `v` 開頭。格式不符就失敗。
2. 指定的版本沒有發佈時失敗，不改用其他版本。
3. 沒有指定時使用最新的已發佈版本；無法得知時失敗。
4. 只決定一次；之後發佈了新版本也不改變。
5. 輸出版本與來源。

| 欄位 | 說明 |
|---|---|
| `requested` | 指定的版本，或 `null` |
| `published` | 已發佈的版本清單 |
| `latest` | 最新的已發佈版本；`null` 表示無法得知 |
| `latest_after_start` | 選填；決定版本後才發佈的新版本 |
| `expect.version`、`expect.source` | 成功時的版本，與 `specified` 或 `automatic` |
| `expect.error` | 失敗時的種類：`invalid-version`、`version-not-found`、`latest-unknown` |

`expect` 只能有成功或失敗其中一組。輸出文字的對應：`specified` 為「指定」，`automatic` 為「自動選」。

## 舊複本的處理：`tests/cases/set-refresh.json`

| 欄位 | 說明 |
|---|---|
| `existing` | `null` 表示沒有舊複本；否則為 `{"manifest": {路徑: 內容} 或 null, "files": {路徑: 內容}}` |
| `force` | 是否指定覆蓋 |
| `download_fails` | 選填；下載中途失敗 |
| `expect.action` | `replace`、`stop` 或 `fail` |
| `expect.modified`、`expect.missing`、`expect.extra` | `stop` 時列出的路徑，依字母排序 |

`manifest` 是舊複本下載時的內容，測試程式由它產生 `SHA256SUMS`；`null` 表示舊複本沒有該檔案，此時全部檔案都是多出的。
下載的整組一定有 `VERSION` 並列在清單內：`manifest` 不是 `null` 且沒有列 `VERSION` 時，測試程式 MUST 在舊複本與清單補上
同一份未修改的 `VERSION`；要測 `VERSION` 被修改或缺少的案例，在 `manifest` 明列它。
`stop` 與 `fail` 之後，原有內容 MUST 完全不變。
