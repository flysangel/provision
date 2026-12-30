# Data Model: Linux 開發工具

沒有資料庫；全部是目標機器上的檔案與 repo 內的檔案。決定的理由見 [research.md](./research.md)。
沒有服務、核心設定或新的帶入值，所以 `none`、`system-container`、`vm`、`physical` 的步驟都相同。

## 固定版本的工具

唯一的定義在 `lib/dev-tools.sh`，每個工具一行，格式與 003 相同：`<工具>|<版本>|<SHA-256>|<網址>`。
校驗碼是 2026-12-30 下載後量測的 SHA-256。

| 工具 | 版本 | 下載網址 | SHA-256 | 上游 |
|---|---|---|---|---|
| go-task | 3.55.0 | `https://github.com/go-task/task/releases/download/v3.55.0/task_linux_amd64.tar.gz` | `82ed42072d958476ee5da1619366bcc6bff06cc567eb1403e83be3b03a21dd03` | 與 `task_checksums.txt` 相同 |
| gemini-cli | 0.74.1 | `https://github.com/google-gemini/gemini-cli/releases/download/v0.74.1/gemini-cli-bundle.zip` | `7d3c358a993cb526c96e18d50cbea5428f192f927dd349d5af9fde592ff3771b` | 沒有校驗碼檔；與 GitHub 列出的 digest 相同 |
| go | 1.27.5 | `https://go.dev/dl/go1.27.5.linux-amd64.tar.gz` | `174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91` | 與 `go.dev/dl/?mode=json` 相同 |

| 工具 | 安裝位置 | 目前版本的來源 |
|---|---|---|
| go-task | `/usr/local/bin/task` | `task --version` |
| gemini-cli | `/usr/local/lib/gemini-cli/`，連結 `/usr/local/bin/gemini` | `gemini --version`；沒有時讀 npm 全域套件的版本 |
| go | `/usr/local/go/` | `/usr/local/go/bin/go version` |

### 狀態

```text
沒有 ───────── 下載、比對、安裝 ─────→ 目標版本 ── 重跑 ─→ 略過，不更動檔案
別的版本 ───── 下載、比對、取代 ─────→ 目標版本（輸出寫明原本的版本，沒有備份）
任何狀態 ───── 下載失敗或校驗碼不符 ─→ 維持原狀，回報失敗
```

- 無法執行或讀不出版本的既有安裝視為別的版本，原本的版本寫「無法判斷」。
- 放入新的內容失敗或中斷時，MUST 還原舊的。
- 略過工具時，仍 MUST 補齊並讀回補全、`PATH` 設定與連結。

## Node.js

主版是 `lib/nodejs.sh` 內單獨一行的 `PROVISION_NODEJS_MAJOR=26`，兩個發行版共用。先決定動作，之後才改動系統：

| 目前的 `node` 與 `npm` | 動作 |
|---|---|
| 沒有 `node` | 安裝主版 26 與 npm |
| 主版 26，有 npm | 略過套件，不更動小版本 |
| 主版 26，沒有 npm | 補上 npm |
| `/usr/bin/node` 是別的主版 | 換成 26，寫明原本的版本 |
| `PATH` 中先找到的不是 `/usr/bin/node` | 停止並寫明位置，不改動系統 |

不論動作為何，都 MUST 讀回 `node` 的主版、`npm --version`，以及全域設定的 `fund` 與 `audit` 都是 `false`。

### 套件來源（只有 Ubuntu）

| 項目 | 值 |
|---|---|
| 來源 | `https://deb.nodesource.com/node_26.x`，suite `nodistro`，component `main` |
| 金鑰 | `https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key` |
| 主金鑰指紋 | `6F71F525282841EEDAF851B42F59B5F99B1BE0B4` |

- 金鑰檔 MUST 剛好含一把主金鑰，且指紋與上表相同，才可放入系統。
- 需要安裝時，其他來源檔已有同一個網址就停止，不改動系統。

## OpenJDK

| 版本 | Ubuntu | Alpine |
|---|---|---|
| 11 | `openjdk-11-jdk` | `openjdk11` |
| 8 | `openjdk-8-jdk` | `openjdk8` |

| 主機狀態 | 預設的 `java` |
|---|---|
| 沒有預設 | 這次安裝的版本 |
| 已有預設，要安裝另一版 | 安裝前固定目前的預設，安裝後讀回並確認沒有改變 |
| 要安裝的版本已存在 | 不更動 |

三種狀態都 MUST 印出目前的預設與版本。

## Python 3（只有 Ubuntu）

套件：`python3`、`python3-pip`、`python3-venv`、`python3-dev`、`python-is-python3`、`build-essential`、`libssl-dev`、`libffi-dev`。

| 全系統 pip 設定 | 值 | 系統 |
|---|---|---|
| `global.timeout` | `60` | 全部 |
| `global.index-url` | `https://pypi.org/simple` | 全部 |
| `global.require-virtualenv` | `true` | 只有沒有 `EXTERNALLY-MANAGED` 的系統（目前是 22.04） |

## Hadoop 建置套件（只有 Ubuntu）

| 類別 | 套件 |
|---|---|
| 建置工具 | `maven`、`ant`、`build-essential`、`autoconf`、`automake`、`libtool`、`cmake`、`pkg-config`、`git` |
| 必要的函式庫 | `zlib1g-dev`、`libssl-dev`、`libsasl2-dev`、`libboost-dev`、`libboost-date-time-dev`、`protobuf-compiler`、`libprotobuf-dev`、`libprotoc-dev`、`libtirpc-dev` |
| 壓縮與選用功能 | `libsnappy-dev`、`bzip2`、`libbz2-dev`、`libzstd-dev`、`libisal-dev`、`libpmem-dev`、`fuse`、`libfuse-dev`、`libcurl4-openssl-dev`、`doxygen` |

JDK 8 由串接的 `openjdk-8` 提供。驗證腳本 MUST 逐項確認每個套件已安裝，並執行 `mvn`、`ant`、`gcc`、`cmake`、`protoc` 的版本指令。

## 目標機器上的檔案

| 檔案 | 由誰寫入 | 用途 |
|---|---|---|
| `/usr/local/bin/task`、`/usr/local/bin/gemini`、`/usr/local/lib/gemini-cli/`、`/usr/local/go/` | 各工具 | 見上方 |
| `/usr/local/share/bash-completion/completions/task` | `go-task` | bash 補全 |
| `/etc/profile.d/provision-go.sh` | `go` | `PATH`；MUST 是 dash 與 Bash 都能執行的寫法，且不重複加入 |
| `/etc/apt/keyrings/provision-nodesource.asc`、`/etc/apt/sources.list.d/provision-nodesource.list` | `nodejs`（Ubuntu） | 比對過指紋的金鑰與套件來源 |
| `/etc/npmrc`（Alpine）、`/usr/etc/npmrc`（Ubuntu） | `nodejs` | npm 全域設定，保留其他內容 |
| `/usr/lib/jvm/forced-jvm` | `openjdk-*`（Alpine） | 固定目前的預設 `java` |
| `/etc/pip.conf` | `python3` | 全系統 pip 設定，保留其他內容 |
