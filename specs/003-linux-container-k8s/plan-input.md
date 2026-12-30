<!-- Created by sdd-grill or sdd-rebuild; you may edit it. One item per line: "- [constraint] ..." must be followed by
the plan, "- [not-a-constraint] ..." is only for its reference. Never write secret values here. -->

# Plan input

- [constraint] 預設 Kubernetes 次版本要同時存在於 Alpine 穩定版套件庫與 Ubuntu 的上游套件庫，且兩邊都有相同次版本的 CRI-O
- [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對
- [constraint] 附帶設定檔（例如 CRI-O 的設定）內嵌在 .sh 腳本，不改變 001 發佈檔案的範圍
- [constraint] 實測沿用 002 的多案例功能，不另外建立一套
- [constraint] 維護工具只用 Python 標準函式庫
- [not-a-constraint] 2026-12-30 查證：Alpine 3.25 community 與 Ubuntu 的上游套件庫都有 Kubernetes 1.37 與 CRI-O 1.37
- [not-a-constraint] 舊的 images 取用 Ubuntu 的 Docker、Podman、kubectl、整組工具，以及 Alpine 的 Podman、整組工具；這些腳本要標示供映像建置使用
- [not-a-constraint] 系統容器內能否執行 Docker 與 Podman 的容器，取決於實測環境是否允許巢狀容器，待實測確認
