# Data Model: 取用、發佈與驗證

全部資料都是檔案，沒有資料庫。決定的理由見 [research.md](./research.md)。

## 腳本

位置：`linux/<發行版>/<名稱>.sh`。識別字是相對於 `linux/` 的路徑，例如 `ubuntu/demo-base.sh`。

| 欄位 | 來源 | 規則 |
|---|---|---|
| 發行版 | 路徑第一段 | `alpine` 或 `ubuntu` |
| 名稱 | 檔名 | 符合 `[a-z0-9][a-z0-9-]*` |
| 說明 | 檔頭 `summary` | 必填，一行，不含 tab |
| 支援的環境 | 檔頭 `environments` | 必填，至少一個：`container`、`system-container`、`vm` |
| 供映像建置使用 | 檔頭 `image-build` | `yes` 或 `no`，省略為 `no`；`yes` 時環境 MUST 包含 `container` |
| 串接的腳本 | `provision_run` 的字面值路徑 | MUST 存在、屬於同一發行版且沒有循環 |

檔頭格式見 [contracts/script-contract.md](./contracts/script-contract.md)。

## 驗證腳本

位置：`linux/<發行版>/<名稱>.verify.sh`。與腳本一對一；不進入 `SHA256SUMS`、索引與下載的整組。

## 支援的系統版本

`linux/run.sh` 內的清單是唯一的執行依據；`tools/platforms.json` 記錄每個版本的實測映像。離線檢查 MUST 確認兩者的版本一致。

| 識別字 | 比對 `/etc/os-release` |
|---|---|
| `alpine-3.25` | `ID=alpine`，`VERSION_ID` 為 `3.25` 或 `3.25.*` |
| `ubuntu-22.04`、`ubuntu-24.04`、`ubuntu-26.04` | `ID=ubuntu`，`VERSION_ID` 完全相同 |

`tools/platforms.json` 每個版本的欄位：容器映像（含 digest）、Incus 映像名稱、VM 映像網址、校驗碼演算法與校驗碼、VM 登入使用者、
提權命令（`doas` 或 `sudo`）。

## 內容指紋

SHA-256。輸入是下列檔案依路徑排序後的「路徑與檔案 SHA-256」清單：

1. 腳本自己與它的驗證腳本。
2. 直接與間接串接的腳本。
3. `run.sh` 與 `lib/common.sh`。

## 實測紀錄

位置：`records/linux/<發行版>/<名稱>/<環境>--<系統版本>.json`。

| 欄位 | 型別 | 規則 |
|---|---|---|
| `schema` | 整數 | 目前為 1 |
| `script` | 字串 | 相對於 repo 的路徑，例如 `linux/ubuntu/demo-base.sh` |
| `environment` | 字串 | 三種環境之一 |
| `platform` | 字串 | 系統版本識別字 |
| `result` | 字串 | `pass`、`skip`、`fail` |
| `reason` | 字串 | `skip` 與 `fail` 必填，使用固定的原因文字 |
| `fingerprint` | 字串 | 實測開始時的內容指紋 |
| `image` | 字串 | 所用映像的 digest、fingerprint 或校驗碼；沒有建立環境時為空 |
| `finished_at` | 字串 | UTC，ISO 8601 |

MUST NOT 包含主機名稱、使用者名稱、本機路徑或腳本輸出。

**有效的通過紀錄**：`result` 為 `pass`，且 `fingerprint` 等於目前內容的指紋。

實測期間指紋改變時，結果 MUST 為 `fail`。

### 結果的決定

```text
沒有宣告這個環境 ──────────────────────────→ skip
有宣告 → 缺少實測工具或無法建立環境 ───────→ fail
       → 第 1 次執行或驗證失敗 ────────────→ fail
       → 第 2 次執行或驗證失敗 ────────────→ fail
       → 沒有 state 行，或兩次 state 不同 ─→ fail
       → 任何時點逾時 ─────────────────────→ fail
       → 其他 ─────────────────────────────→ pass
```

## 發佈版本

| 欄位 | 規則 |
|---|---|
| 版本號 | `X.Y.Z`，各段不得有多餘的前導 0；tag 為 `vX.Y.Z`；不支援預先發佈版 |
| 是否不相容 | 維護者以 `--breaking <說明>` 指定，可重複 |
| 有改動的腳本 | 腳本檔案與上一版不同、新增或移除 |
| 受影響的腳本 | 目前存在，且指紋與上一版不同；第一次發佈為全部 |
| 說明 | 有改動的腳本、因串接或共用檔案而受影響的腳本、不相容之處、支援的系統版本 |
| 附件 | `run.sh`、`SHA256SUMS` |

**狀態**：核對中 → 拒絕，或核對中 → 已發佈。已發佈的版本 MUST NOT 修改。

`SHA256SUMS` 每行為 `<sha256>  linux/<路徑>`，涵蓋 `run.sh`、`lib/`、全部腳本與索引。

## 一趟執行

入口建立的暫存目錄，結束時刪除。

| 欄位 | 規則 |
|---|---|
| 版本 | 只在建立時寫入一次 |
| 來源 | `指定` 或 `自動選` |
| 校驗碼清單 | 該版的 `SHA256SUMS` |
| 已取得的檔案 | 比對通過後才可執行 |

## 下載的整組

位置：目前目錄的 `provision-<發行版>/`。`VERSION` 記錄版本與來源，`SHA256SUMS` 只列這一組的檔案（含 `VERSION`），路徑相對於該目錄。

| 目前狀態 | 沒有指定覆蓋 | 指定覆蓋 |
|---|---|---|
| 不存在 | 建立 | 建立 |
| 未修改 | 換新 | 換新 |
| 有修改、缺少或多出檔案 | 停止並列出 | 換新 |

## 腳本索引

`linux/<發行版>/index.tsv`：UTF-8、LF、第一行為欄名，依路徑排序。欄位依序是 `path`、`summary`、`environments`（逗號分隔）、
`image_build`。`docs/scripts.md` 是同一份資料的完整清單。
