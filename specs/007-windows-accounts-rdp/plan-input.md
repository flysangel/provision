<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] 密碼以環境變數帶入，不接受命令列參數，也不寫入清單、記錄檔或原值記錄
- [constraint] 判斷是否仍為預設密碼時，不可用反覆嘗試登入的方式，以免觸發帳號鎖定
- [constraint] 實測沿用 006 的 Windows VM 流程；維護工具只用 Python 標準函式庫
- [constraint] `.ps1` 一律使用 UTF-8 with BOM；附帶的內容內嵌在腳本
- [constraint] 目標機器上的腳本只用系統內建的 Windows PowerShell 5.1，Python 與 uv 不可成為前置
- [constraint] TermWrap 由本專案自己的腳本安裝與還原，不使用第三方的包裝程式、視窗程式或自動更新
- [constraint] 任何腳本不自行重開機；需要重開機時在結尾說明
- [constraint] 遠端桌面工作階段主機的角色 MUST 由 Windows 內建的功能安裝；只設定機碼不能讓兩人以上同時連線，除非角色已安裝
- [not-a-constraint] TermWrap 上游是 https://github.com/llccd/TermWrap （MIT）；2026-12-30 查證最新發佈版是 v0.7（2026-10-07），原始碼之後仍有更新
- [not-a-constraint] TermWrap-0.7.zip 在 GitHub 顯示的 SHA-256 是 096cc075e4d2ebbf2587f19d5e9a3003181e1d3ae44c514e0532ba222f82afc4，沒有自行下載核對
- [not-a-constraint] TermWrap v0.7 需要 Visual C++ v14 執行階段套件，說明寫安裝後要重開機；只重新啟動遠端桌面服務是否足夠待實測
- [not-a-constraint] 有使用者回報 Windows 11 25H2 使用 TermWrap 最多同時 3 人；原因未確認，規格只要求兩個帳號
- [not-a-constraint] 微軟對原本的 RDP Wrapper 有 HackTool 與 PUA 偵測項目；TermWrap 是否被 Defender 攔截待實測
- [not-a-constraint] TermServ-Manager（以 TermWrap 為基礎，MIT）的安裝與還原流程可供參考，但專案 2026-12-20 才建立，不直接採用
- [not-a-constraint] 授權設定的政策機碼在 HKLM\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services；LicensingMode 2 是每裝置，4 是每使用者
- [not-a-constraint] 沒有加入網域的機器依微軟文件要用每裝置 CAL；2022 的 CAL 不能用在 Server 2025
- [not-a-constraint] 不安裝 Connection Broker 而指定授權伺服器的微軟文章列出 2012 R2 到 2019；2022 與 2025 待實測
- [not-a-constraint] 公開預設密碼共 14 個字元，含大寫、小寫、數字與符號，不含 bigred；bigred 的全名也不可含 provision 或 2026
- [not-a-constraint] 遠端桌面登入的自動驗證需要用戶端；管理者已同意之後在維護者的機器安裝 FreeRDP
- [not-a-constraint] 002 的實測案例目前只支援 console 與 ssh 登入，遠端桌面登入需要擴充
- [not-a-constraint] 舊專案建立的帳號不能自行更改密碼，與「提醒到改掉為止」衝突，不能沿用
- [not-a-constraint] 舊專案的登入設定每次登入都強制覆寫，與 FR-008 不符，不能沿用
- [not-a-constraint] 工作列縮圖設定在 Windows 11 是否有效，待實測確認
