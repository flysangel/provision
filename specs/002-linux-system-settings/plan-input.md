<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] 密碼以環境變數帶入，不接受命令列參數，避免出現在行程清單
- [constraint] 儀表板程式、服務設定與登入訊息等附帶內容內嵌在 .sh 腳本，不改變 001 發佈檔案的範圍
- [constraint] 擴充實測時，001 示範腳本的判定結果與既有紀錄格式維持相容
- [constraint] 維護工具只用 Python 標準函式庫
- [not-a-constraint] images 目前逐支取用：Ubuntu 的 base、bigred、ntp、locale、sshenv、sudopw；Alpine 的 base、bigred、ntp、sshenv、sudopw
- [not-a-constraint] 套用 netplan 可能中斷 VM 實測的 SSH 連線；移除 cloud-init 後，實測用的帳號與網路設定必須仍可使用
