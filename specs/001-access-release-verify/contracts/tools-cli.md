# Contract: 維護工具

使用者：維護者與 GitHub Actions。全部從專案根目錄執行，形式為 `uv run python -m tools <命令>`。

| 命令 | 用途 | 需求 |
|---|---|---|
| `doctor` | 檢查開發環境 | FR-009 |
| `check` | 離線檢查 | FR-010、FR-011 |
| `selftest` | 驗證工具的自我檢查 | FR-012 |
| `test <環境> [--script <路徑>]... [--timeout <秒>]` | 一層實測 | FR-013 到 FR-018 |
| `verify [--timeout <秒>]` | 組合驗證 | FR-019 |
| `index` | 產生索引與清單 | FR-008 |
| `affected` | 列出相對於上一版受影響的腳本 | FR-020 |
| `release <版本> [--breaking <說明>]... [--dry-run]` | 核對並發佈 | FR-020 到 FR-024 |

共同的結束碼：0 為成功，1 為檢查、實測或核對未通過，2 為用法錯誤。

## `doctor`

- 必要命令：`git`、`bash`、`shellcheck`、`shfmt`、`gh`。缺少或版本查詢的輸出不是預期的軟體時失敗，並指出是哪一個。
  ShellCheck 與 shfmt 的版本與固定版本不同時只提示。
- 實測工具：`podman`、`incus`、`qemu-system-x86_64`、`qemu-img`、`cloud-localds`、`ssh`、`ssh-keygen`，以及可讀寫的 `/dev/kvm`。
  缺少時只提示，不影響結束碼。MUST NOT 執行這些命令，因為有的系統以會觸發安裝的替身腳本代替。
- MUST NOT 安裝任何東西。

## `check`

規則見 [script-contract.md](./script-contract.md)。會檢查全部檔案後才結束，不在第一個問題停下。

## `selftest`

- 以 `tests/fixtures/selftest/` 的示範案例執行真正的檢查與判定程式；實測環境換成只在暫存目錄執行的本機版本。
- 案例 MUST 至少涵蓋：通過；沒有宣告而略過；缺少工具；第一次執行失敗；驗證失敗；第二次狀態改變；沒有 `state` 行；逾時；
  以及語法、格式、`strict-mode`、`declaration`、`image-build`、`verify-missing` 各一個違規案例。
- 實際判定與預期不同時失敗，並列出案例、預期與實際。
- MUST NOT 使用網路、容器或 VM。

## `test`

- `<環境>` 為 `container`、`system-container` 或 `vm`。沒有 `--script` 時測全部腳本；`--script` 的路徑例如 `ubuntu/demo-base.sh`，
  不存在時為用法錯誤。
- 對每支腳本的每個支援系統版本，都建立全新的環境，結束後清除，失敗時也一樣。
- 每個結果輸出一行並寫入紀錄：`<通過|略過|失敗> <腳本> <環境> <系統版本>[：原因]`。
- 有任何失敗時結束碼為 1；只有略過時為 0。
- `--timeout` 是每支腳本在每個系統版本的總時限，包含建立環境。預設：容器 600 秒、系統容器 900 秒、VM 1800 秒。
  這些是初始值，沒有量測依據（待確認）。

## `verify`

依序執行 `check`、`selftest`、`test container`、`test system-container`、`test vm`。任一步失敗就中止，並列出沒有執行的步驟。

## `release`

依序核對，同一步內的問題會全部列出：

1. 版本格式正確，且大於上一版；上一版主版號不小於 1 且有 `--breaking` 時，主版號 MUST 增加。
2. 工作目錄乾淨，且 HEAD 等於 `origin/main`。
3. `check` 全部通過。
4. 每支受影響的腳本，在宣告的每種環境與所屬發行版的每個系統版本，都有有效的通過紀錄。

缺少紀錄時每行輸出：`缺少紀錄：<腳本> <環境> <系統版本>（<沒有紀錄|內容已改變|結果為略過|結果為失敗>）`。

核對通過後產生說明與附件，以 `gh` 建立 Release 並標為最新。`--dry-run` 執行相同的核對，印出說明，但不建立任何東西。
無法得知上一版時（例如無法連網）MUST 失敗，MUST NOT 當成第一次發佈。
