# 腳本清單

本檔由 `uv run python -m tools index` 產生，請勿手動修改。

## alpine

| 腳本 | 說明 | 支援的實測環境 | 供映像建置使用 |
|---|---|---|---|
| `alpine/bigred.sh` | 建立可使用 sudo 的 bigred 使用者，設定密碼與更改密碼的提醒 | container, system-container, vm | 是 |
| `alpine/demo-base.sh` | 示範：寫入一個檔案 | container, system-container, vm | 否 |
| `alpine/demo-chain.sh` | 示範：串接 demo-base 並寫入一個檔案 | container, system-container, vm | 是 |
| `alpine/ssh.sh` | 設定 SSH，並產生主機與使用者的金鑰 | container, system-container, vm | 是 |

## ubuntu

| 腳本 | 說明 | 支援的實測環境 | 供映像建置使用 |
|---|---|---|---|
| `ubuntu/bigred.sh` | 建立可使用 sudo 的 bigred 使用者，設定密碼與更改密碼的提醒 | container, system-container, vm | 是 |
| `ubuntu/demo-base.sh` | 示範：寫入一個檔案 | container, system-container, vm | 否 |
| `ubuntu/demo-chain.sh` | 示範：串接 demo-base 並寫入一個檔案 | container, system-container, vm | 是 |
| `ubuntu/ssh.sh` | 設定 SSH，並產生主機與使用者的金鑰 | container, system-container, vm | 是 |
