# Contract: 取用入口 `linux/run.sh`

使用者：下游（`images`、`infra`）與手動執行的人。入口是 POSIX sh，MUST 能以 BusyBox ash、dash 與 bash 執行。

## 取得入口

| 情況 | 網址 |
|---|---|
| 指定版本 | `https://github.com/flysangel/provision/releases/download/v<版本>/run.sh` |
| 最新的已發佈版本 | `https://github.com/flysangel/provision/releases/latest/download/run.sh` |

指定版本時，入口也 MUST 從同一個版本取得，執行時仍 MUST 用 `-v` 或 `PROVISION_VERSION` 指定版本：
入口不會從自己的下載網址推得版本。

```sh
# Alpine（系統內建 BusyBox wget）
wget -O run.sh https://github.com/flysangel/provision/releases/download/v0.1.0/run.sh
sh run.sh -v 0.1.0 alpine/demo-chain.sh
```

全新的 Ubuntu 容器沒有 curl、wget 與 CA 憑證，要由呼叫端先放入 `run.sh`，例如 Dockerfile 的 `ADD <網址> /tmp/run.sh`。

## 用法

```text
sh run.sh [-v <版本>] <發行版>/<名稱>.sh [腳本參數...]
sh run.sh [-v <版本>] download <alpine|ubuntu> [--force]
sh run.sh --help
```

| 輸入 | 說明 |
|---|---|
| `-v <版本>` | `X.Y.Z` 或 `vX.Y.Z`；優先於環境變數 |
| `PROVISION_VERSION` | 同 `-v`；空字串視為沒有指定 |
| `--force` | 只用於 `download`，覆蓋有修改的舊複本 |

腳本路徑之後的參數與其他環境變數原樣傳給腳本；入口 MUST NOT 印出它們，因為可能含有密碼。

只供測試的環境變數：`PROVISION_RELEASE_URL`、`PROVISION_RAW_URL`、`PROVISION_OS_RELEASE`。

## 行為順序

1. 解析參數；格式錯誤就停止。
2. 檢查系統版本、x86-64，以及腳本的發行版與系統相符；不符就停止。到這裡為止 MUST NOT 改動系統。
3. 缺少 bash、curl 或 CA 憑證時補裝。
4. 決定一次版本，並印出版本行。
5. 取得該版的 `SHA256SUMS`、`run.sh`、`lib/common.sh` 與指定的腳本，比對校驗碼後執行。

在下載的整組內執行時，步驟 4 改讀 `VERSION`，步驟 5 直接使用組內的檔案。此時若指定的版本與 `VERSION` 不同，MUST 停止。
步驟 5 與之後串接時取得的檔案 MUST 全部來自步驟 4 決定的版本。

## 輸出

版本行寫到 stdout，每趟只印一次，MUST 是下列其中一種：

```text
provision 版本：1.2.0（指定）
provision 版本：1.2.0（自動選）
```

下載的整組沿用下載時的來源。錯誤寫到 stderr，以 `錯誤：` 開頭。

## 結束碼

| 結束碼 | 意義 |
|---|---|
| 0 | 成功 |
| 2 | 用法或版本格式錯誤 |
| 3 | 不支援的系統版本、架構或發行版不符 |
| 4 | 版本不存在、無法得知最新版本、下載失敗、校驗碼不符，或該版沒有這支腳本 |
| 5 | `download` 因舊複本有修改或多出檔案而停止 |
| 其他 | 腳本自己的結束碼 |

腳本也可能回傳 2 到 5；要區分時以 stderr 為準。

## 下載整組

結果放在目前目錄的 `provision-<發行版>/`，`.sh` 檔都有執行權限，可直接執行 `./provision-ubuntu/ubuntu/demo-base.sh`。
處理舊複本的規則見 [data-model.md](../data-model.md) 的「下載的整組」。停止時每行列出一個檔案：

```text
錯誤：provision-ubuntu 有修改過或多出的檔案，加上 --force 才會覆蓋：
  修改：ubuntu/demo-base.sh
  缺少：ubuntu/demo-chain.sh
  多出：notes.txt
```

任何失敗都 MUST 讓原有的目錄維持原狀。
