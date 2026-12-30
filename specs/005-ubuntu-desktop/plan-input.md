<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] 密碼以環境變數帶入，不接受命令列參數，避免出現在行程清單
- [constraint] 桌面設定、受管原則與勾選安裝器等附帶內容內嵌在 .sh 腳本，不改變 001 發佈檔案的範圍
- [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對
- [constraint] 實測沿用 002 的多案例功能並增加遠端桌面登入，不另外建立一套
- [constraint] 維護工具只用 Python 標準函式庫
- [constraint] 隱藏的捷徑、Chrome 受管原則與擴充功能、VS Code 擴充功能 MUST 與規格「確定的清單」完全相同，plan 不可增減
- [not-a-constraint] 遠端桌面的自動驗證需要用戶端；管理者已同意之後在維護者的機器安裝 FreeRDP，機器已有 Xvfb 與 xdotool
- [not-a-constraint] 不沿用舊清單的 qterminal_drop（三個 Ubuntu 版本都沒有）與 x11vnc（005 不安裝）
- [not-a-constraint] 不沿用舊的 CommandLineFlagSecurityWarningsEnabled（會藏起安全警告）與四個已淘汰的 PrivacySandbox 原則
- [not-a-constraint] 管理者決定移除 Chrome 擴充功能「終結內容農場」與 VS Code 擴充功能 task.vscode-task
- [not-a-constraint] 舊專案把 foxundermoon.shell-format 固定在 7.2.5，沒有找到理由；不再固定，若有問題再提出
- [not-a-constraint] 舊的 images 以 LXQt 腳本建置遠端桌面映像，要標示供映像建置使用
- [not-a-constraint] 勾選安裝器讀取 001 產生的 index.tsv
- [not-a-constraint] 一鍵基準設定會等 cloud-init 結束，桌面安裝同樣不能直接在 infra 的 runcmd 內執行
- [not-a-constraint] Chrome 與 VS Code 的擴充功能會自動更新，無法固定版本；依憲法原則 IX 要列入例外清單並說明理由
- [not-a-constraint] IntelliJ IDEA 開放原始碼版的內容是否等同原本的 Community，待實測確認
