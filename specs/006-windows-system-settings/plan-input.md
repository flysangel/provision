<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] PowerShell 的版本規則與舊複本處理 MUST 讀取 001 的 `tests/cases/version-rules.json` 與 `set-refresh.json` 並通過全部案例，不複製、不略過
- [constraint] 維護工具只用 Python 標準函式庫
- [constraint] 目標機器上的腳本只用系統內建的 Windows PowerShell 5.1，Python 與 uv 不可成為前置
- [constraint] `.ps1` 一律使用 UTF-8 with BOM；舊專案實測沒有 BOM 的中文腳本以 `-File` 執行會解析失敗
- [constraint] 單支腳本不依賴同目錄的其他檔案；需要的範本與設定內嵌
- [constraint] 擴充實測與發佈時，Linux 的紀錄格式與判定維持相容
- [constraint] 讀回狀態的管道不可依賴被測的設定；OpenSSH 套用與還原時不能只靠 SSH
- [constraint] 任何腳本不等待按鍵或視窗，也不自行重開機
- [constraint] 管理者完成磁碟擴充與評估版登記並同意之後，才安裝 swtpm、FreeRDP 或下載映像
- [not-a-constraint] 2026-12-30 查證：評估版 ISO 為 Server 2022 5.04 GB、Server 2025 6.01 GB、Windows 11 Enterprise 24H2 5.39 GB、Windows 10 Enterprise 22H2 5.55 GB
- [not-a-constraint] 實機驗證估計需要 100 GB 以上的可用磁碟（未量測）；磁碟不足時可一次只保留一個版本的 ISO 與底層
- [not-a-constraint] 評估版 Server 為 180 天且要在 10 天內連網啟用，Windows 11 為 90 天；頁面沒有公布校驗碼，要自行量測並寫明
- [not-a-constraint] 001 的發佈工具目前只認得 `linux/`，發佈內容、紀錄路徑、指紋與發佈說明都要擴充
- [not-a-constraint] 舊的 infra 由 cloudbase-init 以 SYSTEM 身分取用單支腳本；取用指令要在它自己的 repo 修改
- [not-a-constraint] 舊專案的還原會重置全部電源計劃並移除原有的 OpenSSH Client，與 FR-016、FR-017 不符，不能沿用
- [not-a-constraint] 舊專案以 QEMU 實測過 Server 2025：SATA 磁碟與 e1000 網卡不需另外的驅動程式；其他三個版本待確認
- [not-a-constraint] IIS Crypto CLI 的下載網址不含版本，2026-12-30 查證為 4.0；上游換版後校驗碼會不符
