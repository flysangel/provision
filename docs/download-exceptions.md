# 下載例外清單

constitution 原則 IX：直接下載的檔案 MUST 固定版本並比對校驗碼；只有上游僅提供最新版的軟體可以例外，
MUST 列在本清單並說明理由。

| 軟體／來源 | 用途 | 理由 | 補償措施 |
|---|---|---|---|
| Incus 映像（`images.linuxcontainers.org`） | 只用於維護者機器上的系統容器實測；目標機器上的腳本不使用 | 這個來源只保留最近的組建，無法長期釘住版本 | 實測紀錄記下所用映像的 fingerprint；Incus 下載時會比對映像索引的雜湊（待確認） |
| Google Chrome（`dl.google.com` 套件庫） | `ubuntu/chrome.sh` 安裝的瀏覽器 | 上游的套件庫只提供最新版 | 套件庫簽章；金鑰比對指紋；輸出寫明版本 |
| Lens（`downloads.k8slens.dev` 套件庫） | `ubuntu/lens.sh` 安裝的 Kubernetes 管理工具 | 上游的套件庫只提供最新版 | 套件庫簽章；金鑰比對指紋；輸出寫明版本 |
| GitKraken（`release.gitkraken.com`） | `ubuntu/gitkraken.sh` 安裝的 Git 圖形介面 | 上游只公布最新版的下載網址，沒有校驗碼 | HTTPS；安裝前確認套件名稱與版本；輸出寫明版本 |
| Postman（`dl.pstmn.io`） | `ubuntu/postman.sh` 安裝的 API 測試工具 | 上游只公布最新版的下載網址，沒有校驗碼 | HTTPS；安裝前確認 `package.json` 的名稱與版本；輸出寫明版本 |
| Chrome 擴充功能（Chrome 線上應用程式商店） | `ubuntu/chrome.sh` 以受管原則安裝 | 由 Chrome 從商店安裝並自動更新，無法固定 | 清單由規格確定 |
| VS Code 擴充功能（Visual Studio Marketplace） | `ubuntu/vscode.sh` 為使用者安裝 | 由 VS Code 從商店安裝並自動更新，無法固定 | 清單由規格確定；輸出寫明安裝的版本 |
