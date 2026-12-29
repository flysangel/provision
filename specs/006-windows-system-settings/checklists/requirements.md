# Specification Quality Checklist: Windows 系統設定

**Purpose**: 進入規劃前，確認規格完整且品質足夠
**Created**: 2026-12-29
**Feature**: [spec.md](../spec.md)

## Content Quality

- [x] No implementation details (languages, frameworks, APIs)
- [x] Focused on user value and business needs
- [x] Written for non-technical stakeholders
- [x] All mandatory sections completed

## Requirement Completeness

- [x] No [NEEDS CLARIFICATION] markers remain
- [ ] Requirements are testable and unambiguous
- [x] Success criteria are measurable
- [x] Success criteria are technology-agnostic (no implementation details)
- [ ] All acceptance scenarios are defined
- [ ] Edge cases are identified
- [ ] Scope is clearly bounded
- [ ] Dependencies and assumptions identified

## Feature Readiness

- [ ] All functional requirements have clear acceptance criteria
- [x] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001 與 002 審查：10 項成立，6 項不成立。先前的勾選是腳本一次打勾，
不是審查結果，以這次為準。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases；R 開頭的建議會改變或新增規則，
D 開頭的只補清楚定義或情境。建議都還沒有寫入 `spec.md`。標「查證」的是 2026-12-30 查詢上游得到的結果，「舊專案」指重生前的腳本。

### 不成立的項目

**Requirements are testable and unambiguous**

- 支援版本只寫「Windows 10」與「Windows 11」，沒有功能更新版本與版次，腳本無法判斷何時拒絕（R1）。
- FR-007：沒有寫固定版本、校驗碼，以及已有別的版本時怎麼做（R3、D1）。
- FR-009：「最佳實務範本」沒有寫是哪個版本、結果應該是什麼；不同版本的內容不同（D2）。
- FR-015、FR-016：還原後記錄是否保留、從未套用時還原怎麼做都沒有寫（R2）。
- FR-019：沒有說明還原需要重開機才生效的設定時，是否再重開機後讀回（D5）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 判斷 | 缺什麼 | 建議 |
|---|---|---|---|
| 001 | 部分 | US1-1；單支取用的版本規則沒有情境 | D3 |
| 002 | 有（US3-5 到 US3-10） | 單支取用沒有寫在 FR | D3 |
| 003 | 部分 | US3-1；沒有「預設開啟」 | D4 |
| 004 | 有（US3-3、US3-4） | | |
| 005 | 有（US3-2） | | |
| 006 | 無 | 只在 Edge | D4 |
| 007 | 部分 | US1-1 只寫「該設定生效」 | D1 |
| 008 | 部分 | 同上；pagefile 有 US1-3，不支援休眠在 Edge | D1 |
| 009 | 部分 | US1-3；預期狀態沒有定義 | D2 |
| 010 | 部分 | 校驗碼不符只在 Edge | D2 |
| 011 | 有（US1-1、US2-1） | 之後新增的網卡沒有說明 | D1 |
| 012 | 部分 | 沒有從另一台機器連線、服務自動啟動 | D1 |
| 013 | 部分 | 只有 US1-1 | D1 |
| 014 | 部分 | 只有 US1-1；重開機後是否仍有效沒有 | D1 |
| 015 | 有（US2-2） | | |
| 016 | 有（US2-1、US2-4） | 重複還原見上 | R2 |
| 017 | 有（US2-3） | | |
| 018 | 無 | | D4 |
| 019 | 有（US4-1、US4-2） | 定義問題見上 | D5 |
| 020 | 部分 | US4-3 只有「能核對」，沒有缺少時拒絕 | D5 |

**Edge cases are identified**

- 沒有涵蓋：還原兩次、從未套用就還原（R2）、防毒軟體或下載來源讓檔案內容改變（D2）、機器指向 WSUS 而無法取得 OpenSSH（D6）。

**Scope is clearly bounded**

- 版本與版次的範圍不明（R1）。Server Core 是否支援也只能從 US3-4 推測（D6）。

**Dependencies and assumptions identified**

- 映像與 VM 已留給 plan，但沒有列出目前缺少的條件（見「實機驗證可行性」），也沒有說明離線檢查怎麼涵蓋 PowerShell（R4）。

### 成立的項目與判斷依據

- 無實作細節（兩項）：IIS Crypto、WSUS 是要使用或設定的對象本身。使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；
  必填章節完整；沒有 [NEEDS CLARIFICATION]，FR-018 的「待確認」指舊專案沒有驗證依據。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都可計數，並有對應的 FR。
- 主要流程：單項套用、還原、整批與勾選、自動驗證各有一個 User Story。

### 與 constitution 和其他規格的一致性

- **還原與原則 VIII 衝突**：FR-016 規定沒有記錄時設成 Windows 預設值。若還原後清除記錄，第二次還原會把已回到原值的設定改成預設值；
  從未套用的機器執行整批還原，也會改掉它原本的設定。這違反「重複執行 MUST 得到相同結果」與 US2 的目的（R2）。
- **原則 VII**：沒列入的版本 MUST 拒絕，需要明確的清單（R1）。
- **原則 IX 與 FR-010**：查證 IIS Crypto CLI 的下載網址不含版本，目前是 4.0（2025-02-13）。上游換版後，已發佈的 provision 版本會因校驗碼
  不符而無法套用 TLS。這是既有「上游下架時會失敗」代價的同一類，補寫清楚即可（D2）。
- **001 FR-010**：每支腳本都要檢查語法與格式，但本規格的離線檢查只涵蓋互相對應（R4）。
- **001 的發佈工具只處理 Linux**：發佈內容、紀錄路徑、指紋與發佈說明都只認得 `linux/`；FR-020 需要擴充，不改 001 的規格。
- **001 FR-005、FR-007**：版本規則與舊複本的情境（US3-5 到 US3-10）一致，並可直接使用 001 的共用案例檔。

### 建議修改：會改變或新增規則（待維護者決定）

- **R1（新增 FR-021）** 「支援的版本是 Windows Server 2022 與 2025（Standard、Datacenter，含桌面體驗）、Windows 10 22H2，以及一個寫明功能更新版本的
  Windows 11；用戶端只支援 Pro、Enterprise 與 Education。其他版本與版次 MUST 在改動系統之前拒絕。Windows 11 的版本由 plan 依驗證映像寫明。」
- **R2（FR-016、US2-4、Edge）** 改為：「還原成功後 MUST 標記為已還原；沒有套用過或已還原的項目，還原時 MUST 標明『略過』。
  只有確定套用過、但記錄遺失或損壞時，才使用 Windows 預設值並說明。還原後再套用時，MUST 重新記下當時的值。」007 的 FR-015 使用同一規則。
- **R3（FR-007）** 補上：「機器已有 7-Zip 時 MUST 標明『略過』，不更換版本；由本專案安裝的則換成目標版本。」否則還原時無法回到原本的版本。
- **R4（FR-018 補上）** 「離線檢查 MUST 另外涵蓋每支 Windows 腳本的語法、編碼、檔頭與成對的驗證腳本；語法 MUST 以 Windows PowerShell 5.1 檢查，
  在推送時由 GitHub 的 Windows 執行環境執行。發佈步驟 MUST 確認要發佈的 commit 已通過該檢查。」

### 建議修改：只補清楚定義或情境

- **D1（FR-007 到 FR-014）** 「每項設定的預期狀態由 plan 逐項列出，驗證時逐項讀回。」FR-007 補「固定版本並比對校驗碼」；
  FR-011 補「只處理執行當時存在的網路介面」；FR-012 補「以另一台機器實際連線 22 埠確認」；FR-014 補「以政策值確認，重開機後仍有效，
  不以更新服務的啟動類型判定」。
- **D2（FR-009、FR-010、Edge）** 「最佳實務範本指 plan 固定的 IIS Crypto 版本內建的 Best Practices；TLS 1.0 與 1.1 為停用。
  上游換版而校驗碼不符時依 Edge 停止，需要新的 provision 版本才能套用。」
- **D3（FR-001、US1 新增情境）** 「單支取用同樣依 001 的 FR-002 到 FR-004。」「指定版本執行時來自該版本並標示為指定的；不指定時使用最新的
  已發佈版本並標示為自動選的；版本不存在時停止。」
- **D4（US3 新增情境）** 「不改旗標時本功能的項目都會執行」；「同時套用 OpenSSH 與停用自動更新時，前者先執行且成功」；
  「旗標、選單或腳本少了其中一個時，離線結構檢查失敗並指出是哪一項」。
- **D5（FR-019、FR-020、US4）** 「還原需要重開機的設定時，MUST 重開機後再讀回。」US4-3 加上「缺少任一版本的通過紀錄時拒絕發佈」。
- **D6（Edge、Assumptions）** 「機器指向 WSUS 且它不提供 OpenSSH：停止並回報失敗，說明原因。」「Server Core 不列入支援，
  沒有圖形介面的情境以 SSH 工作階段驗證。」查證 Server 2025 已內建 OpenSSH，還原時只恢復服務與防火牆。

### 實機驗證可行性（2026-12-30 只查證，沒有下載或安裝）

結論：**這台機器的運算能力足夠，但目前還不能進行；缺映像、磁碟空間與數個工具。**

| 項目 | 需要 | 目前 | 判斷 |
|---|---|---|---|
| 虛擬化 | KVM | `/dev/kvm` 可用，001 的 VM 實測已在此執行 | 足夠 |
| 處理器、記憶體 | 每台 2 核心以上、4 GB 以上；舊專案使用 4 核心、6 GB | 8 核心、31 GB，可用約 25 GB | 足夠，建議一次一台 |
| 韌體 | Windows 11 需要 UEFI、Secure Boot | 已有 OVMF 與 Secure Boot 版本 | 足夠 |
| TPM 2.0 | Windows 11 需要 | 沒有 `swtpm`（Ubuntu 24.04 套件庫有） | 缺 |
| 磁碟 | 四個 ISO 共 22.0 GB；加上四個安裝好的底層與執行時的差異，估計要 100 GB 以上可用 | 可用約 29 GB | 不足 |
| 映像 | 四個版本的安裝 ISO | 沒有找到 | 缺 |
| 無人安裝 | 應答檔與製作 ISO 的工具 | 有 `genisoimage`、`7z`；沒有 `xorriso`、`wimlib` | 可進行，後兩者視作法而定 |
| 遠端桌面用戶端 | 007 以實際登入的使用者確認 | 有 Xvfb；沒有 FreeRDP | 007 缺 |

- 下載來源（查證，只讀取標頭，都回應 200）：微軟評估版的 Server 2022（5.04 GB）、Server 2025（6.01 GB）、Windows 11 Enterprise 24H2（5.39 GB）、
  Windows 10 Enterprise 22H2（5.55 GB）。評估中心的 Windows 10 頁面已轉址到 Windows 11 的文章，檔案隨時可能移除。
- 授權（查證評估中心）：需要登記；Server 是 180 天且要在 10 天內連網啟用，Windows 11 是 90 天。頁面沒有公布校驗碼，要自行量測並寫明。
  完整的評估授權條款沒有讀到，能否長期用於自動驗證待確認。
- 微軟的最低需求（查證）：Windows 11 為 4 GB 記憶體與 64 GB 磁碟；Server 為 2 GB（桌面體驗）與 32 GB 磁碟。虛擬磁碟可以只佔實際用量。
- 舊專案已用 QEMU 實測過 Server 2025：SATA 磁碟與 e1000 網卡不需另外的驅動程式。其他三個版本的無人安裝待確認。
- 100 GB 是依一般安裝大小的估計，沒有量測；實際用量、安裝時間與 Windows 11 在此機器的安裝都待確認。

### 建議的 plan-input.md 項目

- [constraint] PowerShell 的版本規則與舊複本處理 MUST 讀取 001 的 `tests/cases/version-rules.json` 與 `set-refresh.json` 並通過全部案例，不複製、不略過
- [constraint] 維護工具只用 Python 標準函式庫
- [constraint] 目標機器上的腳本只用系統內建的 Windows PowerShell 5.1，Python 與 uv 不可成為前置
- [constraint] `.ps1` 一律使用 UTF-8 with BOM；舊專案實測沒有 BOM 的中文腳本以 `-File` 執行會解析失敗
- [constraint] 單支腳本不依賴同目錄的其他檔案；需要的範本與設定內嵌
- [constraint] 擴充實測與發佈時，Linux 的紀錄格式與判定維持相容
- [constraint] 讀回狀態的管道不可依賴被測的設定；OpenSSH 套用與還原時不能只靠 SSH
- [constraint] 任何腳本不等待按鍵或視窗，也不自行重開機
- [not-a-constraint] 舊的 infra 由 cloudbase-init 以 SYSTEM 身分取用單支腳本；取用指令要在它自己的 repo 修改
- [not-a-constraint] 磁碟不足時可一次只保留一個版本的 ISO 與底層，但仍要先實測用量
- [not-a-constraint] 舊專案的還原會重置全部電源計劃並移除原有的 OpenSSH Client，與 FR-016、FR-017 不符，不能沿用
