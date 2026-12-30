# Quickstart: 驗證 Linux 開發工具

實作完成後依序執行。指令都從專案根目錄執行；腳本與案例的約定見 [contracts/scripts.md](./contracts/scripts.md)。

## 前置

與 [002 的 quickstart](../002-linux-system-settings/quickstart.md) 相同。還沒有 `incus-admin` 群組權限的 session，
系統容器的指令以 `sg incus-admin -c '<指令>'` 執行。

## 1. 不需容器或 VM 的檢查

三個指令互不相依，可以同時執行：

```sh
uv run python -m unittest discover -s tests -t .
uv run python -m tools check
uv run python -m tools selftest
```

預期：全部以 0 結束。單元測試涵蓋：

- 工具表的格式；發行版的腳本沒有另外寫版本或 Node.js 主版。
- 校驗碼不符時，原有的檔案與目錄不變；取代後沒有備份或暫存檔；放入失敗時還原。
- Node.js 的動作表（[data-model](./data-model.md#nodejs)），以及金鑰指紋不符、多一把主金鑰時停止。
- `provision-go.sh` 重複載入時不重複加入路徑。
- 001 到 003 的紀錄仍是有效的通過紀錄。

## 2. 單支腳本的實測

三層互不影響，可以同時執行；一次的 VM 數量依本機記憶體決定，每個 2 GB。

```sh
uv run python -m tools test container --script alpine/go-task.sh --script ubuntu/go-task.sh
uv run python -m tools test system-container --script alpine/nodejs.sh --script ubuntu/nodejs.sh
uv run python -m tools test vm --script ubuntu/go.sh --script ubuntu/python3.sh
```

預期：每個案例與每個系統版本各有一行「通過」，結束碼為 0。

## 3. 案例與驗收情境

每支腳本的案例 MUST 至少涵蓋下表。「登入」是一般使用者的新登入。

| 腳本 | 環境 | 案例 | 對應 |
|---|---|---|---|
| 全部 | 三層 | 全新安裝；登入後可執行；第二次標明「略過」且狀態不變 | SC-001、SC-003 |
| `nodejs` | 三層 | 主版等於 `lib/nodejs.sh` 的值；登入後以 npm 安裝套件，沒有 fund 與 audit 訊息 | US1-1、SC-002 |
| `nodejs` | 容器 | 已有別的主版（Ubuntu 為自己的套件加上 npm，Alpine 為 3.22 的套件）：換成目標主版並寫明原本的版本 | Edge |
| `nodejs` | 容器 | `/usr/local/bin/node` 已存在（預期失敗）；套件與來源不變 | 原則 VIII |
| `nodejs` | 容器，只有 Ubuntu | 固定的指紋被改掉（預期失敗）；來源與金鑰不變 | 原則 IX |
| `gemini-cli` | 三層 | 沒有 Node.js 時自動補齊；版本等於工具表；安裝目錄沒有 `package.json` | US1-2、US1-6 |
| `gemini-cli` | 容器 | 已用 npm 安裝別的版本：只留下新的一份 | US3-1 |
| `openjdk-11`、`openjdk-8` | 三層 | 沒有預設時成為預設 | US1-3 |
| `openjdk-11`、`openjdk-8` | 容器 | 已有另一版：兩版都可執行，預設不變，輸出說明目前的預設 | US1-4 |
| `go-task` | 三層 | 版本等於工具表；登入 Bash 後有補全 | US1-3、US1-5、US1-6 |
| `go` | 三層 | 登入後編譯並執行一個程式 | US2-1 |
| `python3` | 三層 | `sh -c` 可執行 `python` 與 `pip`；設定值讀回；登入後在虛擬環境從原始碼安裝含 C 擴充的套件；虛擬環境外的安裝被拒絕，系統套件不變 | US2-2、US2-4 |
| `python3` | 容器 | pip 設定檔已有其他設定：保留 | Edge |
| `hadoop-build` | 三層 | 清單逐項已安裝；工具可執行 | US2-3 |
| `hadoop-build` | 容器 | 已有 OpenJDK 11 為預設：預設不變 | US1-4 |
| `go-task`、`gemini-cli`、`go` | 容器 | 已有別的版本：換成目標版本、寫明原本的版本、沒有備份 | US3-1、SC-004 |
| `go-task`、`gemini-cli`、`go` | 容器 | 校驗碼不符（預期失敗）：原有的安裝不變 | US3-3 |

## 4. 映像建置與發行版限制

```sh
podman run --rm --cgroups=disabled -v "$PWD/linux:/src:ro" public.ecr.aws/docker/library/alpine:3.25 sh -c '
  cp -r /src /set && cd /set && printf "0.0.0-dev\n指定\n" >VERSION && touch SHA256SUMS &&
  sh run.sh alpine/go-task.sh && task --version
  sh run.sh alpine/go.sh; echo "結束碼：$?"; sh run.sh ubuntu/go.sh; echo "結束碼：$?"'
```

預期：go-task 回報成功並印出版本；後兩個指令都以非 0 結束，且沒有安裝任何東西。

## 5. 全部實測與發佈核對

```sh
uv run python -m tools verify
uv run python -m tools affected
```

預期：五個步驟全部通過並更新 `records/`；`affected` 列出 004 的 13 支腳本。
001 到 003 的紀錄是否失效，以單元測試 `test_repo_records_are_valid` 為準。
