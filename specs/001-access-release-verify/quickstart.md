# Quickstart: 驗證取用、發佈與驗證功能

實作完成後，依序執行來確認功能成立。指令都從專案根目錄執行；格式與結束碼見 [contracts/](./contracts/)。

## 前置

- 必要：`uv`、`git`、`bash`、`shellcheck`、`shfmt`、`gh`。
- 實測：Podman、Incus、QEMU 與 KVM、`cloud-localds`、OpenSSH 用戶端。

```sh
uv run python -m tools doctor
```

預期：缺少必要命令時結束碼為 1；只缺實測工具時列出提示，結束碼為 0。

## 1. 單元測試與離線檢查（不需容器或 VM）

```sh
uv run python -m unittest discover -s tests -t .
uv run python -m tools check
uv run python -m tools selftest
```

預期：全部結束碼為 0。涵蓋 US1-1 到 US1-3、US1-5、US1-6、US2-1、US2-4、US2-7 到 US2-13、US3、US4 的判斷邏輯，以及 US5。

推送分支後，在 GitHub Actions 確認同樣的檢查自動執行（US2-2）。

## 2. 三層實測

```sh
uv run python -m tools test container --script ubuntu/demo-chain.sh
uv run python -m tools verify
```

預期：

- 第一個指令只測 `ubuntu/demo-chain.sh`，三個 Ubuntu 版本各一行「通過」（US2-5）。
- 第二個指令依序執行五個步驟，全部通過，並更新 `records/`（US2-3、US2-6、FR-019）。

逾時（US2-12）：

```sh
uv run python -m tools test vm --script alpine/demo-base.sh --timeout 5
```

預期：結果為「失敗」並寫明逾時，結束碼為 1，沒有留下 VM。之後 MUST 重跑一次通過的實測，因為這次會覆寫紀錄。

## 3. 發佈

紀錄 commit 並合併到 `main` 後，先只核對：

```sh
uv run python -m tools affected
uv run python -m tools release 0.1.0 --dry-run
```

預期：第一次發佈時全部腳本都受影響；核對通過並印出說明。以下情況 MUST 拒絕：

- 移走一個紀錄檔：列出缺少的腳本、環境與系統版本（US3-2）。
- 修改示範腳本後不重測：列為「內容已改變」（US3-3）。

這兩種情況在工作目錄有改動時會先被步驟 2 擋下，所以由單元測試以暫時的 git repo 驗證；此處只確認正常情況。

維護者決定發佈時，執行不含 `--dry-run` 的相同指令。US1-1 需要兩個發佈版，之後再發佈 `0.1.1`。

## 4. 從 GitHub 取用（發佈後）

在沒有任何憑證的乾淨環境執行：

```sh
podman run --rm --cgroups=disabled public.ecr.aws/docker/library/alpine:3.25 sh -c '
  wget -qO /tmp/run.sh https://github.com/flysangel/provision/releases/latest/download/run.sh &&
  sh /tmp/run.sh alpine/demo-chain.sh'
```

預期：版本行標示「自動選」，且只印一次；`demo-base` 與 `demo-chain` 都成功（US1-2、US1-4）。
改從 `v0.1.0` 的網址取得入口並加上 `-v 0.1.0`，版本行為 `0.1.0（指定）`（US1-1）。

不支援的系統（US1-6）：把 `run.sh` 掛入 `ubuntu:20.04` 容器後執行。預期結束碼為 3，且沒有安裝任何套件。

## 5. 下載整組（發佈後）

在受支援的 Ubuntu 上，於空目錄執行：

```sh
sh run.sh -v 0.1.0 download ubuntu
sh run.sh -v 0.1.0 download ubuntu
echo '# 修改' >> provision-ubuntu/ubuntu/demo-base.sh
sh run.sh -v 0.1.0 download ubuntu
sh run.sh -v 0.1.0 download ubuntu --force
```

預期：前兩次成功；第三次結束碼為 5 並列出 `ubuntu/demo-base.sh`，修改仍在；第四次成功並換成新的內容（US4）。
