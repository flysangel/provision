# Quickstart: 驗證 Windows 帳號、遠端桌面與登入設定

實作完成後依序執行，指令都從專案根目錄執行。約定見 [contracts/scripts.md](./contracts/scripts.md)、
[contracts/tools-cli.md](./contracts/tools-cli.md) 與 [contracts/test-cases.md](./contracts/test-cases.md)。

## 1. 不需要 Windows 的檢查

```sh
uv run python -m unittest discover -s tests -t .
uv run python -m tools check
uv run python -m tools selftest
```

預期：全部以 0 結束。單元測試涵蓋：

- `termwrap` 或 `rds-host` 的旗標是 `true` 時檢查失敗；其他項目是 `false` 時也失敗。
- 第二個內嵌區段不同、缺少或出現在不該有的腳本時，指出檔案。
- `steps` 的每個格式錯誤都被指出；案例檔含密碼的值時拒絕。
- 006 七個項目的 28 份紀錄仍有效；Linux 的紀錄與判定不變。

推送由維護者決定。推送後 GitHub 的 `check` 與 `windows` 工作 MUST 成功；需要 PowerShell 5.1 的測試在那裡執行，包含清單的解析、
密碼狀態的判斷順序，以及腳本結束時提醒仍會印出。

## 2. 實機驗證的前置

```sh
uv run python -m tools doctor
```

預期：沒有缺少 `xfreerdp3`、`Xvfb`、`swtpm`、`genisoimage`。四個底層沿用 006；過期時依
[006 的步驟](../006-windows-system-settings/quickstart.md#3-實機驗證的前置需要管理者先完成) 重建。

## 3. 先確認會影響設計的事

完整實測之前先跑這幾項，結果寫回 [research.md](./research.md)：

```sh
uv run python -m tools test windows-vm --script windows/termwrap.ps1 --platform windows-11-24h2
uv run python -m tools test windows-vm --script windows/rds-host.ps1 --platform windows-server-2025
uv run python -m tools test windows-vm --script windows/logon-settings.ps1 --platform windows-11-24h2
```

預期：Windows 11 兩個帳號同時連線、Server 2025 三個帳號同時連線、三項登入設定都由登入的使用者讀回。
另以截圖確認工作列縮圖已停用。任何一項在備案後仍做不到時停止並回報維護者，不得改寫 spec 或宣稱支援。

## 4. 完整的實機驗證

```sh
uv run python -m tools test windows-vm
```

預期：每支腳本、案例與系統各有一行「通過」，結束碼為 0。`records/windows/` 有 15 支腳本乘四個系統共 60 份通過紀錄；
不適用的系統以「在改動前拒絕」的案例通過。之後完成
[由人確認的項目](./contracts/test-cases.md#由人確認一次)。

紀錄與輸出中不得有測試密碼；`Provision-2026` 是公開的預設值，可以出現。

## 5. 發佈前的核對

```sh
uv run python -m tools affected
uv run python -m tools release <版本> --dry-run
```

預期：缺少任何一份紀錄時拒絕並指出是哪一份。README 已寫明 TermWrap 的授權風險、防毒可能攔截與 Windows 更新後可能失效，
以及 RDS CAL 由使用者取得、120 天寬限期與到期的影響。
