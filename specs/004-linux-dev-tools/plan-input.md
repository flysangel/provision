<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] Node.js 主版以 Alpine 穩定版提供的為準（目前是 26），Ubuntu 使用提供同一主版的上游套件庫
- [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對；不執行上游的安裝腳本
- [constraint] 實測沿用 002 的多案例功能，不另外建立一套
- [constraint] 維護工具只用 Python 標準函式庫
- [not-a-constraint] go-task 由 images 在 Alpine 建置時取用，要標示供映像建置使用
- [not-a-constraint] Gemini CLI 的 GitHub Release 有 gemini-cli-bundle.zip，可能避開固定 npm 相依套件的問題；能否獨立執行待確認
- [not-a-constraint] Ubuntu 22.04 的系統 Python 可能沒有內建的套件保護，要另外以全系統 pip 設定達成；待實測確認
- [not-a-constraint] 舊專案的 Hadoop 套件清單可作起點；舊專案的 Node.js 主版是 22，且執行 NodeSource 的安裝腳本，兩者都不能沿用
