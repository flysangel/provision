# Quickstart: 驗證 Windows 系統設定

實作完成後依序執行，指令都從專案根目錄執行。約定見 [contracts/scripts.md](./contracts/scripts.md)、
[contracts/tools-cli.md](./contracts/tools-cli.md) 與 [contracts/test-cases.md](./contracts/test-cases.md)。

## 1. 不需要 Windows 的檢查

三個指令互不相依，可以同時執行：

```sh
uv run python -m unittest discover -s tests -t .
uv run python -m tools check
uv run python -m tools selftest
```

預期：全部以 0 結束。單元測試涵蓋：

- 每一條 Windows 離線規則都有一個違規案例，並指出檔案或項目（US4-4、US4-5）。
- 既有的 Linux 紀錄仍是有效的通過紀錄，Linux 的指紋與判定不變。
- 缺少任一項目在任一系統的紀錄、`check` 或 `windows` 工作沒有成功時，拒絕發佈（US4-3、US4-6）。
- 還原不完整的假案例判定為失敗（US4-2）。

需要 PowerShell 5.1 的測試在 Linux 顯示為 skip，由下一節執行。

## 2. GitHub 的 Windows 執行環境

推送由維護者決定。推送後查看該 commit 的 `check` 與 `windows` 兩個工作。

`windows` 工作執行：

```sh
uv run python -m tools windows-syntax
uv run python -m unittest discover -s tests -t .
```

預期：兩個工作都成功；`version-rules.json` 與 `set-refresh.json` 的全部案例都執行且通過，沒有 skip。
在測試分支放入一支有語法錯誤的 `.ps1`，`windows` 工作 MUST 失敗並指出檔案與行號。

## 3. 實機驗證的前置（需要管理者先完成）

**下列事項全部完成並由管理者同意之前，MUST NOT 安裝工具或下載映像。**

1. 磁碟已擴充，空間足夠。
2. 已登記微軟評估版並同意條款。
3. 已同意安裝 `swtpm`。

之後由維護者：

```sh
sudo apt-get install --no-install-recommends swtpm
uv run python -m tools doctor
uv run python -m tools windows-image measure <ISO 的路徑>
```

把量測的 SHA-256 寫入 `tools/windows-platforms.json` 並註明日期，再逐一建立底層：

```sh
uv run python -m tools windows-image build windows-server-2025 --iso <ISO 的路徑>
```

預期：印出系統識別字、版次、啟用狀態與磁碟用量。先完成 Server 2025，再做其他三個。
空間不足時，一次只保留一個系統：完成第 4 節後以 `windows-image remove` 刪除底層，再換下一個。

## 4. 實機驗證

先測一項，確認流程可用：

```sh
uv run python -m tools test windows-vm --script windows/power.ps1 --platform windows-server-2025
```

再測全部：

```sh
uv run python -m tools test windows-vm
```

預期：每支腳本、每個案例與每個系統各有一行「通過」，結束碼為 0；`records/windows/` 有九支腳本乘四個系統共 36 份紀錄。
案例與驗收情境的對應見 [test-cases.md](./contracts/test-cases.md#必要的案例)。

另外由人確認一次，結果寫回 [research.md](./research.md)：

- 在四個系統的桌面開啟選單，勾選兩項，複製的指令能執行。
- 開啟幾個文件後，開始功能表、跳躍清單與檔案總管沒有出現最近使用的文件；側邊欄沒有 OneDrive。

## 5. 發佈前的核對

```sh
uv run python -m tools affected
uv run python -m tools release <版本> --dry-run
```

預期：受影響的腳本包含 `windows/`；說明列出四個 Windows 版本。刪除任一份 Windows 紀錄後再執行，MUST 拒絕並指出缺少哪一份。

## 6. 發佈後

在一台支援的 Windows 上，依 [取得腳本](./contracts/scripts.md#取得腳本) 執行一支腳本，分別指定與不指定版本。
預期：版本行分別標示「指定」與「自動選」，過程不需操作。
