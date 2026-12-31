# 腳本清單

本檔由 `uv run python -m tools index` 產生，請勿手動修改。

## alpine

| 腳本 | 說明 | 支援的實測環境 | 供映像建置使用 |
|---|---|---|---|
| `alpine/apk.sh` | 只啟用穩定版的 main 與 community 套件來源 | container, system-container, vm | 否 |
| `alpine/base.sh` | 基礎系統初始化：登入訊息、常用工具、guest agent、MKS 儀表板與 DNS | container, system-container, vm | 是 |
| `alpine/baseline.sh` | 一鍵基準設定：把主機一次設定到可用的狀態 | container, system-container, vm | 否 |
| `alpine/bigred.sh` | 建立可使用 sudo 的 bigred 使用者，設定密碼與更改密碼的提醒 | container, system-container, vm | 是 |
| `alpine/boot-scripts.sh` | 啟用開機腳本服務 | system-container, vm | 否 |
| `alpine/demo-base.sh` | 示範：寫入一個檔案 | container, system-container, vm | 否 |
| `alpine/demo-chain.sh` | 示範：串接 demo-base 並寫入一個檔案 | container, system-container, vm | 是 |
| `alpine/docker.sh` | 安裝 Docker 與 Compose，並啟動服務 | container, system-container, vm | 是 |
| `alpine/gemini-cli.sh` | 安裝固定版本的 Gemini CLI，缺少 Node.js 時一併安裝 | container, system-container, vm | 否 |
| `alpine/go-task.sh` | 安裝固定版本的 go-task（命令是 task）與 bash 補全 | container, system-container, vm | 是 |
| `alpine/hadolint.sh` | 安裝 hadolint | container, system-container, vm | 否 |
| `alpine/helm.sh` | 安裝 helm | container, system-container, vm | 否 |
| `alpine/k8s-tools.sh` | 一次安裝 kind、kubectl、krew、kustomize、kube-linter、helm 與 hadolint | container, system-container, vm | 是 |
| `alpine/kind.sh` | 安裝 kind；已有 Podman 時另建立名為 kind 的容器網路 | container, system-container, vm | 否 |
| `alpine/krew.sh` | 為 root 與每個 /home 使用者安裝 krew，並設定執行路徑 | container, system-container, vm | 否 |
| `alpine/kube-linter.sh` | 安裝 kube-linter | container, system-container, vm | 否 |
| `alpine/kubectl.sh` | 安裝固定版本的 kubectl 與 bash 補全；已有節點套件的 kubectl 時略過 | container, system-container, vm | 是 |
| `alpine/kubernetes.sh` | 準備 Kubernetes 節點：CRI-O、kubeadm、kubelet、kubectl、etcd 客戶端與節點設定 | container, system-container, vm | 否 |
| `alpine/kustomize.sh` | 安裝 kustomize | container, system-container, vm | 否 |
| `alpine/network.sh` | 啟用 IPv4 轉送、關閉 ICMP redirect、停用 IPv6 | container, system-container, vm | 否 |
| `alpine/nodejs.sh` | 安裝 Node.js 與 npm，並關閉 npm 的 fund 與 audit 訊息 | container, system-container, vm | 否 |
| `alpine/openjdk-11.sh` | 安裝 OpenJDK 11，不更動既有的預設 java | container, system-container, vm | 否 |
| `alpine/openjdk-8.sh` | 安裝 OpenJDK 8，不更動既有的預設 java | container, system-container, vm | 否 |
| `alpine/podman.sh` | 安裝 Podman、skopeo、buildah 與 catatonit，並設定核心模組、資源上限與 shared 掛載 | container, system-container, vm | 是 |
| `alpine/ssh.sh` | 設定 SSH，並產生主機與使用者的金鑰 | container, system-container, vm | 是 |
| `alpine/sudo.sh` | 鎖定 root 密碼，管理群組使用 sudo 不需密碼 | container, system-container, vm | 是 |
| `alpine/swap-off.sh` | 停用 swap，並刪除實際當作 swap 使用的檔案 | vm | 否 |
| `alpine/swap-on.sh` | 啟用 swap，大小為記憶體加 2 GiB | vm | 否 |
| `alpine/time.sh` | 設定時區，並以 chrony 向指定的伺服器校時 | container, system-container, vm | 是 |
| `alpine/vcluster.sh` | 安裝 vcluster | container, system-container, vm | 否 |
| `alpine/virtctl.sh` | 安裝 virtctl | container, system-container, vm | 否 |

## ubuntu

| 腳本 | 說明 | 支援的實測環境 | 供映像建置使用 |
|---|---|---|---|
| `ubuntu/apt.sh` | 設定 apt 套件來源並停用自動更新 | container, system-container, vm | 否 |
| `ubuntu/base.sh` | 基礎系統初始化：登入訊息、常用工具、guest agent 與 MKS 儀表板 | container, system-container, vm | 是 |
| `ubuntu/baseline.sh` | 一鍵基準設定：把主機一次設定到可用的狀態 | container, system-container, vm | 否 |
| `ubuntu/bigred.sh` | 建立可使用 sudo 的 bigred 使用者，設定密碼與更改密碼的提醒 | container, system-container, vm | 是 |
| `ubuntu/boot-scripts.sh` | 啟用開機腳本服務 | container, system-container, vm | 否 |
| `ubuntu/chrome.sh` | 安裝 Google Chrome 與受管原則 | container, system-container, vm | 否 |
| `ubuntu/cloud-init-remove.sh` | 等待 cloud-init 與套件管理結束後移除 cloud-init | system-container, vm | 否 |
| `ubuntu/demo-base.sh` | 示範：寫入一個檔案 | container, system-container, vm | 否 |
| `ubuntu/demo-chain.sh` | 示範：串接 demo-base 並寫入一個檔案 | container, system-container, vm | 是 |
| `ubuntu/docker.sh` | 安裝 Docker、Compose 與 buildx，並啟動服務 | container, system-container, vm | 是 |
| `ubuntu/gemini-cli.sh` | 安裝固定版本的 Gemini CLI，缺少 Node.js 時一併安裝 | container, system-container, vm | 否 |
| `ubuntu/gitkraken.sh` | 安裝 GitKraken | container, system-container, vm | 否 |
| `ubuntu/go-task.sh` | 安裝固定版本的 go-task（命令是 task）與 bash 補全 | container, system-container, vm | 是 |
| `ubuntu/go.sh` | 安裝固定版本的 Go，並讓所有使用者登入後都能使用 | container, system-container, vm | 否 |
| `ubuntu/gpicview.sh` | 安裝 gpicview 圖片檢視器 | container, system-container, vm | 否 |
| `ubuntu/hadolint.sh` | 安裝 hadolint | container, system-container, vm | 否 |
| `ubuntu/hadoop-build.sh` | 安裝編譯 Hadoop 原生程式碼所需的工具與開發函式庫 | container, system-container, vm | 否 |
| `ubuntu/helm.sh` | 安裝 helm | container, system-container, vm | 否 |
| `ubuntu/intellij-idea.sh` | 安裝 IntelliJ IDEA | container, system-container, vm | 否 |
| `ubuntu/k8s-tools.sh` | 一次安裝 kind、kubectl、krew、kustomize、kube-linter、helm 與 hadolint | container, system-container, vm | 是 |
| `ubuntu/kind.sh` | 安裝 kind；已有 Podman 時另建立名為 kind 的容器網路 | container, system-container, vm | 否 |
| `ubuntu/krew.sh` | 為 root 與每個 /home 使用者安裝 krew，並設定執行路徑 | container, system-container, vm | 否 |
| `ubuntu/kube-linter.sh` | 安裝 kube-linter | container, system-container, vm | 否 |
| `ubuntu/kubectl.sh` | 安裝固定版本的 kubectl 與 bash 補全；已有節點套件的 kubectl 時略過 | container, system-container, vm | 是 |
| `ubuntu/kubernetes.sh` | 安裝 CRI-O、kubeadm、kubelet、kubectl 與 etcd 客戶端，準備 Kubernetes 節點 | container, system-container, vm | 否 |
| `ubuntu/kustomize.sh` | 安裝 kustomize | container, system-container, vm | 否 |
| `ubuntu/lens.sh` | 安裝 Lens | container, system-container, vm | 否 |
| `ubuntu/libreoffice.sh` | 安裝 LibreOffice 與正體中文介面、說明 | container, system-container, vm | 否 |
| `ubuntu/locale.sh` | 設定語系與鍵盤 | container, system-container, vm | 是 |
| `ubuntu/lxqt.sh` | 安裝可遠端登入的 LXQt 桌面、注音輸入法與勾選安裝器 | container, system-container, vm | 是 |
| `ubuntu/netplan.sh` | DHCP 改以網卡位址識別，並附上靜態 IP 範本 | vm | 否 |
| `ubuntu/network.sh` | 啟用 IPv4 轉送、關閉 ICMP redirect、停用 IPv6 | container, system-container, vm | 否 |
| `ubuntu/nodejs.sh` | 安裝 Node.js 與 npm，並關閉 npm 的 fund 與 audit 訊息 | container, system-container, vm | 否 |
| `ubuntu/openjdk-11.sh` | 安裝 OpenJDK 11，不更動既有的預設 java | container, system-container, vm | 否 |
| `ubuntu/openjdk-8.sh` | 安裝 OpenJDK 8，不更動既有的預設 java | container, system-container, vm | 否 |
| `ubuntu/podman.sh` | 安裝 Podman、skopeo、buildah 與 catatonit，並設定核心模組與資源上限 | container, system-container, vm | 是 |
| `ubuntu/postman.sh` | 安裝 Postman | container, system-container, vm | 否 |
| `ubuntu/python3.sh` | 安裝 Python 3、pip、虛擬環境與編譯 C 擴充所需的套件 | container, system-container, vm | 否 |
| `ubuntu/ssh.sh` | 設定 SSH，並產生主機與使用者的金鑰 | container, system-container, vm | 是 |
| `ubuntu/sudo.sh` | 鎖定 root 密碼，管理群組使用 sudo 不需密碼 | container, system-container, vm | 是 |
| `ubuntu/swap-off.sh` | 停用 swap，並刪除實際當作 swap 使用的檔案 | vm | 否 |
| `ubuntu/swap-on.sh` | 啟用 swap，大小為記憶體加 2 GiB | vm | 否 |
| `ubuntu/time.sh` | 設定時區，並以 chrony 向指定的伺服器校時 | container, system-container, vm | 是 |
| `ubuntu/vcluster.sh` | 安裝 vcluster | container, system-container, vm | 否 |
| `ubuntu/virtctl.sh` | 安裝 virtctl | container, system-container, vm | 否 |
| `ubuntu/vlc.sh` | 安裝 VLC 媒體播放器 | container, system-container, vm | 否 |
| `ubuntu/vscode.sh` | 安裝 VS Code、繁體中文字型與擴充功能 | container, system-container, vm | 否 |
| `ubuntu/xfce.sh` | 安裝 XFCE、遠端桌面、注音輸入法與 Firefox | container, system-container, vm | 是 |

## windows

| 腳本 | 說明 | 支援的系統 |
|---|---|---|
| `windows/7zip.ps1` | 安裝 7-Zip | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/system-tweaks.ps1` | 隱藏最近使用項目與 OneDrive 側邊欄、關閉休眠並固定 pagefile 大小 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/tls.ps1` | 以 IIS Crypto 的最佳實務範本調整 TLS 通訊協定與加密套件 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/ipv6.ps1` | 停用現有網路介面的 IPv6 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/power.ps1` | 啟用平衡電源計劃，並停用顯示、睡眠與休眠逾時 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/openssh.ps1` | 安裝 OpenSSH 並開放 22 埠 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/windows-update.ps1` | 停用自動更新 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/logon-settings.ps1` | 註冊每個使用者第一次登入時套用的介面設定 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/accounts.ps1` | 建立可遠端登入的帳號 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/hide-shutdown.ps1` | 隱藏所有工作階段的關機選項 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/termwrap.ps1` | 以 TermWrap 讓多人同時使用遠端桌面（有授權風險） | windows-10-22h2, windows-11-24h2 |
| `windows/rds-host.ps1` | 安裝遠端桌面工作階段主機，讓多人同時連線 | windows-server-2022, windows-server-2025 |
| `windows/provision.ps1` | 整批套用或還原，以及下載整包 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/menu.ps1` | 以本機網頁勾選設定項目，產生整批指令 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
| `windows/remote-desktop-status.ps1` | 檢查多人同時使用遠端桌面的狀態 | windows-server-2022, windows-server-2025, windows-10-22h2, windows-11-24h2 |
