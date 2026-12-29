<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] 在目標機器上執行的腳本與驗證腳本：Linux 用 Bash，Windows 用系統內建的 Windows PowerShell 5.1
- [constraint] 維護工具（離線檢查、實測流程、受影響腳本的計算、實測紀錄核對、發佈）用 Python，以 uv 執行；Python 與 uv MUST NOT 成為目標機器的前置
- [constraint] Alpine 與 Ubuntu 共用一支 POSIX sh 入口，負責補裝 bash 與 curl、決定並印出版本，再執行指定的 Bash 腳本
- [constraint] 版本規則的 Bash 與 PowerShell 實作 MUST 共用同一組測試案例
- [constraint] Linux 腳本的副檔名用 .sh
- [constraint] 維護工具只用 Python 標準函式庫
- [not-a-constraint] 下游 images 與 infra 的取用指令會因為共用入口而需要跟著改；修改在它們各自的 repo 進行
