# Quickstart: 驗證 Linux 系統設定

實作完成後依序執行。指令都從專案根目錄執行；腳本與案例的約定見 [contracts/](./contracts/)。

## 前置

與 [001 的 quickstart](../001-access-release-verify/quickstart.md) 相同。執行系統容器實測的帳號 MUST 能使用 Incus；
剛加入 `incus-admin` 群組而還沒重新登入時，以 `sg incus-admin -c '<指令>'` 執行。

```sh
uv run python -m tools doctor
```

## 1. 不需容器或 VM 的檢查

```sh
uv run python -m unittest discover -s tests -t .
uv run python -m tools check
uv run python -m tools selftest
```

預期：全部以 0 結束。單元測試涵蓋：

- 任一案例失敗時判定為失敗（US5-2）；修改案例定義後指紋改變（US5-3）。
- 其他腳本新增案例時，沒有案例的腳本指紋不變（US5-4）。
- 001 的 24 筆紀錄仍是有效的通過紀錄。

## 2. 單支腳本的實測

互不相依的層可以同時執行：

```sh
uv run python -m tools test container --script ubuntu/bigred.sh --script alpine/bigred.sh
uv run python -m tools test system-container --script ubuntu/ssh.sh --script alpine/ssh.sh
uv run python -m tools test vm --script ubuntu/baseline.sh --script alpine/baseline.sh
```

預期：每個案例與每個系統版本各有一行「通過」，結束碼為 0。

## 3. 案例與驗收情境

每支腳本的案例 MUST 至少涵蓋下表；標示重開機的情境使用 `reboot`。

| 腳本 | 案例 | 對應 |
|---|---|---|
| `baseline` | 全新 VM，執行兩次、重開機，逐項讀回；輸出的最後一行是提醒，且提醒只有一次 | US1-1 到 US1-4、FR-003、FR-007、SC-001 |
| `base` | VM 重開機後登入，確認登入訊息、工具、guest agent 與 tty1；放入 `.info` 後顯示它 | US1-5 |
| `base` | 容器與系統容器：略過的項目沒有留下改動 | US3-3、US5-1、US5-5 |
| `base`（Alpine） | 覆寫 DNS；採用 DHCP 後重開機 | US4-3、US4-4、US4-9 |
| `bigred` | 沒有帶入密碼：結尾、console 與 SSH 登入都提醒 | US2-1 |
| `bigred` | 改掉預設密碼後重跑：密碼不變，不再提醒 | US2-2、US2-3、SC-003、SC-004 |
| `bigred` | 帳號已存在時帶入密碼；全新主機帶入非預設密碼 | US2-4、US2-5 |
| `bigred` | 帶入的密碼等於公開預設值：仍然提醒 | FR-007 |
| `bigred` | UID 被占用（預期失敗）；已存在但 UID 不同 | Edge |
| `ssh` | 以產生的金鑰登入自己；ssh-rsa、環境檔、拒絕 root | US3-1、US3-5 |
| `ssh` | 已有金鑰：不覆寫 | US3-2 |
| `ssh` | 容器：沒有任何私鑰；比較兩個容器的金鑰 | US3-3、US3-4、SC-005 |
| `swap-on` | 大小與重開機；已有 swap 時略過；空間不足（預期失敗） | US4-1、Edge |
| `swap-off` | 停用與重開機；名稱像 swap 的檔案仍在 | US4-2、Edge |
| `network` | 重開機後讀回；Ubuntu 的網卡沒有 IPv6 位址 | US4-6 |
| `time` | 預設值；覆寫時區與校時伺服器；容器內服務沒有啟動 | US4-3、US4-4、US5-1 |
| `boot-scripts` | 放入腳本後重開機 | US4-7 |
| `apk`、`apt` | 只啟用穩定來源；停用自動更新；覆寫鏡射站（`apt`） | US4-3、US4-4、US4-8、US4-10 |
| `cloud-init-remove` | cloud-init 或套件管理進行中時等待；重開機後可連線 | US4-11 |
| `cloud-init-remove` | 套件鎖不釋放（預期失敗）：cloud-init 仍在 | Edge |
| `locale` | console 與 SSH 登入的語系 | US4-12 |
| `netplan` | 第一次套用；第二次標明「略過」 | US4-13、US4-14 |
| `sudo` | 有可使用 sudo 的帳號；沒有時預期失敗且 root 未鎖定 | FR-017、Edge |

每支腳本都不先執行其他腳本就能通過（US4-5）；只有 `sudo` 以前置建立可使用 sudo 的帳號。

## 4. 映像建置

以一個容器依序執行 `base`、`bigred`、`time`、`locale`（只有 Ubuntu）、`ssh`、`sudo`（US4-15）：

```sh
podman run --rm --cgroups=disabled -v "$PWD/linux:/src:ro" public.ecr.aws/docker/library/ubuntu:24.04 bash -c '
  cp -r /src /set && cd /set && printf "0.0.0-dev\n指定\n" >VERSION && touch SHA256SUMS &&
  for s in base bigred time locale ssh sudo; do sh run.sh ubuntu/$s.sh || exit 1; done
  find / -xdev \( -name "ssh_host_*_key" -o -name "id_*" \) -type f -path "*ssh*"'
```

預期：以 0 結束，只有完整系統才有的步驟標明「略過」，`find` 沒有列出任何私鑰。Alpine 使用 `alpine:3.25`、`sh` 與 `alpine/` 的腳本，去掉 `locale`。

## 5. 全部實測與發佈核對

```sh
uv run python -m tools verify
uv run python -m tools affected
```

預期：五個步驟全部通過並更新 `records/`。`affected` 列出 002 的全部腳本；有上一版時不列出 001 的示範腳本。
修改任一案例定義後不重測，`release <版本> --dry-run` MUST 把該腳本列為「內容已改變」（由單元測試以暫時的 git repo 驗證）。
