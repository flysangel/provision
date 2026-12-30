<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] US3、FR-009 到 FR-013 與 SC-005 等待管理者決定替代方案；決定並修改規格之前不可規劃或實作
- [constraint] 密碼以環境變數帶入，不接受命令列參數，也不寫入清單、記錄檔或原值記錄
- [constraint] 判斷是否仍為預設密碼時，不可用反覆嘗試登入的方式，以免觸發帳號鎖定
- [constraint] 實測沿用 006 的 Windows VM 流程；維護工具只用 Python 標準函式庫
- [constraint] `.ps1` 一律使用 UTF-8 with BOM；附帶的內容內嵌在腳本
- [constraint] 目標機器上的腳本只用系統內建的 Windows PowerShell 5.1，Python 與 uv 不可成為前置
- [not-a-constraint] 遠端桌面登入的自動驗證需要用戶端；管理者已同意之後在維護者的機器安裝 FreeRDP
- [not-a-constraint] 002 的實測案例目前只支援 console 與 ssh 登入，遠端桌面登入需要擴充
- [not-a-constraint] 舊專案建立的帳號不能自行更改密碼，與「提醒到改掉為止」衝突，不能沿用
- [not-a-constraint] 舊專案的登入設定每次登入都強制覆寫，與 FR-008 不符，不能沿用
- [not-a-constraint] 舊專案的 RDP Wrapper 安裝會等待視窗關閉；管理者已決定不採用停在 2017 年的主程式
- [not-a-constraint] 工作列縮圖設定在 Windows 11 是否有效，待實測確認
