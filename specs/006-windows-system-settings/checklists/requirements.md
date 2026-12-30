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
- [x] Requirements are testable and unambiguous
- [x] Success criteria are measurable
- [x] Success criteria are technology-agnostic (no implementation details)
- [x] All acceptance scenarios are defined
- [x] Edge cases are identified
- [x] Scope is clearly bounded
- [x] Dependencies and assumptions identified

## Feature Readiness

- [x] All functional requirements have clear acceptance criteria
- [x] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001 與 002 審查兩次。第一次有 6 項不成立；維護者採用全部建議（R1 到 R4、D1 到 D6）並寫入規格後，
第二次審查 16 項都成立。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases。
規格成立不代表可以開始實機驗證，前置條件見「實機驗證可行性」。

### 先前不成立、修改後成立的項目

**Requirements are testable and unambiguous**：已寫明支援的版本與版次（FR-021）、7-Zip 的版本規則（FR-007）、最佳實務範本的定義（FR-009）、
重複還原與記錄遺失的處理（FR-015、FR-016），以及還原後重開機再讀回（FR-019）。各項設定的預期狀態由 plan 逐項列出。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 對應情境 | FR | 對應情境 |
|---|---|---|---|
| 001 | US1-1、US1-5 到 US1-7 | 012 | US1-1、US1-8、Edge |
| 002 | US3-5 到 US3-10 | 013 | US1-1、US1-2 |
| 003 | US3-1、US3-11 | 014 | US1-1、US1-11 |
| 004 | US3-3、US3-4 | 015 | US2-2、US2-6 |
| 005 | US3-2 | 016 | US2-1、US2-4、US2-5 |
| 006 | US3-12 | 017 | US2-3 |
| 007 | US1-9、US1-10、Edge | 018 | US4-4 到 US4-6 |
| 008 | US1-1、US1-3、Edge | 019 | US4-1、US4-2 |
| 009 | US1-3 | 020 | US4-3 |
| 010 | Edge | 021 | US1-4 |
| 011 | US1-1、US2-1 | | |

FR-008、FR-009、FR-013 的「生效」以 plan 逐項列出的預期狀態判定。

**Edge cases are identified**：補上重複還原、下載內容被改動、7-Zip 下架，以及指向 WSUS 而無法取得 OpenSSH。

**Scope is clearly bounded**：FR-021 列出版本與版次，Server Core 列入「不包含」。

**Dependencies and assumptions identified**：寫明實機驗證的前置條件與留給 plan 的項目；離線檢查涵蓋 PowerShell（FR-018）。

### 原本成立的 10 項與判斷依據（修改後仍成立）

- 無實作細節（兩項）：IIS Crypto、WSUS、OpenSSH 是要使用或設定的對象本身；Windows PowerShell 5.1 是目標機器內建的執行環境，屬於驗證條件。
- 使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；必填章節完整；沒有 [NEEDS CLARIFICATION]，
  FR-018 的「待確認」指舊專案沒有驗證依據。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都可計數，並有對應的 FR。
- 主要流程：單項套用、還原、整批與勾選、自動驗證各有一個 User Story。

### 超出建議文字的內容

- 7-Zip 下架或校驗碼不符時停止（Edge），以及 SC-002 的「再還原一次時值不變」，都是既有規則的結果。

### 與 constitution 和其他規格的一致性

- 先前指出的兩個問題已解決：重複還原不會再把原值改成預設值（原則 VIII），沒列入的版本會拒絕（原則 VII）。
- 001 的發佈工具只處理 Linux，FR-020 需要擴充工具；不必改 001 的規格。
- constitution、001 到 005：沒有發現新的矛盾。

### 實機驗證可行性（2026-12-30 只查證，沒有下載或安裝）

結論：**這台機器的運算能力足夠，但目前還不能進行；缺映像、磁碟空間與數個工具。**

| 項目 | 需要 | 目前 | 判斷 |
|---|---|---|---|
| 虛擬化 | KVM | `/dev/kvm` 可用，001 的 VM 實測已在此執行 | 足夠 |
| 處理器、記憶體 | 每台 2 核心以上、4 GB 以上；舊專案使用 4 核心、6 GB | 8 核心、31 GB，可用約 25 GB | 足夠，建議一次一台 |
| 韌體 | Windows 11 需要 UEFI、Secure Boot | 已有 OVMF 與 Secure Boot 版本 | 足夠 |
| TPM 2.0 | Windows 11 需要 | 沒有 `swtpm`（Ubuntu 24.04 套件庫有） | 缺，同意後安裝 |
| 磁碟 | 四個 ISO 共 22.0 GB；加上四個安裝好的底層與執行時的差異，估計要 100 GB 以上可用 | 可用約 29 GB | 不足，管理者會擴充 |
| 映像 | 四個版本的安裝 ISO | 沒有找到 | 缺 |
| 無人安裝 | 應答檔與製作 ISO 的工具 | 有 `genisoimage`、`7z`；沒有 `xorriso`、`wimlib` | 可進行，後兩者視作法而定 |
| 遠端桌面用戶端 | 007 以實際登入的使用者確認 | 有 Xvfb；沒有 FreeRDP | 007 缺，同意後安裝 |

- 下載來源（查證，只讀取標頭，都回應 200）：微軟評估版的 Server 2022（5.04 GB）、Server 2025（6.01 GB）、Windows 11 Enterprise 24H2（5.39 GB）、
  Windows 10 Enterprise 22H2（5.55 GB）。評估中心的 Windows 10 頁面已轉址到 Windows 11 的文章，檔案隨時可能移除。
- 授權（查證評估中心）：需要登記；Server 是 180 天且要在 10 天內連網啟用，Windows 11 是 90 天。頁面沒有公布校驗碼，要自行量測並寫明。
  完整的評估授權條款沒有讀到，能否長期用於自動驗證待確認。
- 微軟的最低需求（查證）：Windows 11 為 4 GB 記憶體與 64 GB 磁碟；Server 為 2 GB（桌面體驗）與 32 GB 磁碟。虛擬磁碟可以只佔實際用量。
- 舊專案已用 QEMU 實測過 Server 2025：SATA 磁碟與 e1000 網卡不需另外的驅動程式。其他三個版本的無人安裝待確認。
- 100 GB 是依一般安裝大小的估計，沒有量測；實際用量、安裝時間與 Windows 11 在此機器的安裝都待確認。
