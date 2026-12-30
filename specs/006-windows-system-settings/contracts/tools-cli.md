# Contract: 維護工具的擴充

在 [001 的維護工具](../../001-access-release-verify/contracts/tools-cli.md) 上增加下列內容。沒有提到的行為不變；結束碼的意義相同。

| 命令 | 用途 | 執行的系統 |
|---|---|---|
| `check` | 增加 Windows 的結構檢查 | 不需要 Windows |
| `embed` | 把 `windows/lib/common.ps1` 寫入每支腳本的共用區段 | 任何 |
| `windows-syntax` | 以 Windows PowerShell 5.1 檢查全部 `.ps1` 的語法 | 只限 Windows |
| `windows-image measure <ISO>` | 印出 ISO 的大小與 SHA-256 | 維護者的機器 |
| `windows-image build <系統> --iso <ISO>` | 無人安裝並產生唯讀底層 | 維護者的機器 |
| `windows-image remove <系統>` | 刪除該系統的底層 | 維護者的機器 |
| `test windows-vm [--script <路徑>]... [--platform <系統>]... [--timeout <秒>]` | Windows 的實機驗證 | 維護者的機器 |

## `check`

| 代號 | 規則 |
|---|---|
| `windows-encoding` | repo 內全部 `.ps1` 是 UTF-8 with BOM，換行是 LF |
| `windows-header` | 檔頭、`param` 與嚴格模式完整且順序正確 |
| `windows-common` | 共用區段與 `windows/lib/common.ps1` 逐位元組相同 |
| `windows-items` | 旗標、選單、腳本、驗證腳本與案例檔的項目完全相同；`openssh` 在 `windows-update` 之前 |
| `windows-forbidden` | 沒有等待輸入或視窗、重開機的指令；沒有 `RDPMultiSession` |
| `windows-platforms` | 支援清單與 `tools/windows-platforms.json` 一致 |
| `binary` | repo 內沒有執行檔、安裝檔或函式庫（依檔案開頭與副檔名判斷） |
| `cases` | `cases/windows/` 的格式正確 |

`windows-items` 的原因 MUST 寫明是哪個項目、缺少哪一種。`docs/scripts.md` 增加 Windows 一節，沿用 `index` 規則。
`check` MUST NOT 宣稱檢查過 PowerShell 語法。

## `windows-syntax`

以 `powershell.exe` 的剖析器檢查，不執行腳本。每個問題輸出 `<檔案>: windows-syntax: 第 <行> 行：<原因>`。
不是 Windows、找不到 `powershell.exe` 或版本不是 5.1 時，結束碼為 1。

## `windows-image`

- MUST NOT 下載 ISO 或安裝任何工具。
- `build` 在 `sha256` 是 `null`、ISO 不符、缺少工具或磁碟空間不足時，於建立任何檔案前停止。
- 完成前 MUST 確認代理程式有回應、系統識別字正確，且 Server 已啟用；任一項失敗就不留下底層。
- `remove` 只刪除工具自己在快取目錄建立的檔案，不刪除 ISO。

## `test windows-vm`

- `--script` 例如 `windows/openssh.ps1`；沒有時測全部，含 `provision.ps1` 與 `menu.ps1`。
- 依 [test-cases.md](./test-cases.md) 判定並寫入紀錄。以 `--platform` 只測部分系統時，只寫那些系統的紀錄。
- 沒有底層、底層過期或缺少工具時，結果是失敗。
- 一次執行一台 VM。`--timeout` 是每個案例的總時限，預設 7200 秒（初始值，待確認）。

## `verify`、`doctor`

- `verify` 在三層 Linux 實測之後加上 `test windows-vm`。
- `doctor` 另外提示缺少的 `genisoimage`、`swtpm` 與 OVMF；缺少時不影響結束碼，也不安裝。

## `affected` 與 `release`

- 同時計算 `linux/` 與 `windows/` 的腳本；Windows 的指紋見 [data-model.md](../data-model.md#內容指紋)。上一版沒有 `windows/` 時全部視為新增。
- 離線檢查之後、核對紀錄之前，MUST 確認 HEAD 的 `check` 與 `windows` 兩個 GitHub Actions 工作都已成功；不符時列出工作名稱與狀態並拒絕。
- 受影響的 Windows 腳本缺少任一系統的有效通過紀錄時拒絕，格式與 Linux 相同。
- 附件增加 `windows/` 的全部 `.ps1`，不含驗證腳本；`SHA256SUMS` 增加 `windows/` 的發佈檔案。
- 說明的支援系統增加四個 Windows 版本與實測的版次。
