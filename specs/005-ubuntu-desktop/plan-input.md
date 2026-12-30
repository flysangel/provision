<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] 密碼以環境變數帶入，不接受命令列參數，避免出現在行程清單
- [constraint] 桌面設定、受管原則與勾選安裝器等附帶內容內嵌在 .sh 腳本，不改變 001 發佈檔案的範圍
- [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對
- [constraint] 實測沿用 002 的多案例功能並增加遠端桌面登入，不另外建立一套
- [constraint] 維護工具只用 Python 標準函式庫
- [not-a-constraint] 遠端桌面的自動驗證需要用戶端；管理者已同意之後在維護者的機器安裝 FreeRDP，機器已有 Xvfb 與 xdotool
- [not-a-constraint] 舊專案隱藏的捷徑是 qterminal_drop、qterminal-drop、x11vnc、vim、debian-uxterm、debian-xterm
- [not-a-constraint] 舊的 images 以 LXQt 腳本建置遠端桌面映像，要標示供映像建置使用
- [not-a-constraint] 勾選安裝器讀取 001 產生的 index.tsv
- [not-a-constraint] 一鍵基準設定會等 cloud-init 結束，桌面安裝同樣不能直接在 infra 的 runcmd 內執行
- [not-a-constraint] Chrome 與 VS Code 的擴充功能會自動更新，無法固定版本；依憲法原則 IX 要列入例外清單並說明理由
- [not-a-constraint] IntelliJ IDEA 開放原始碼版的內容是否等同原本的 Community，待實測確認
