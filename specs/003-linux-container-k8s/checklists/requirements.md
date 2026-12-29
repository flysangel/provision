# Specification Quality Checklist: Linux 容器與 Kubernetes 工具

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
- [x] Scope is clearly bounded
- [ ] Dependencies and assumptions identified

## Feature Readiness

- [ ] All functional requirements have clear acceptance criteria
- [ ] User scenarios cover primary flows
- [x] Feature meets measurable outcomes defined in Success Criteria
- [x] No implementation details leak into specification

## Notes

2026-12-30 逐項對照 `spec.md`、constitution v1.1.0、001 與 002 審查：10 項成立，6 項不成立。先前的勾選是腳本一次打勾，
不是審查結果，以這次為準。US1-3 表示 User Story 1 的第 3 個驗收情境，Edge 表示 Edge Cases；R 開頭的建議會改變或新增規則，
D 開頭的只補清楚定義或情境。建議都還沒有寫入 `spec.md`。標「查證」的是 2026-12-30 查詢上游得到的結果，「舊專案」指重生前的腳本。

### 不成立的項目

**Requirements are testable and unambiguous**

- FR-003：「啟用服務」沒有寫判定方式。還沒執行 `kubeadm init` 或 `join` 之前，kubelet 會反覆重新啟動，不能以「執行中」判定（D1）。
- FR-004：Alpine 只有一個可用的次版本，「可指定別的次版本」在 Alpine 做不到（R2）。
- FR-006、FR-012：只說明次版本不同；次版本相同、修補版本不同時怎麼做沒有寫，SC-003 卻要求不更動（D2）。
- FR-011 與 FR-003：節點套件與單獨安裝的 kubectl 同時存在時沒有規則（R1）。
- FR-013：只分「有沒有服務管理程式」，沒有說明系統容器；與 002 FR-025 的四種環境不一致（D3）。

**All acceptance scenarios are defined**，以及 **All functional requirements have clear acceptance criteria**

| FR | 判斷 | 缺什麼 | 建議 |
|---|---|---|---|
| 001 | 部分 | US1-1 沒有 Ubuntu 的 buildx，也沒有重開機 | D4 |
| 002 | 部分 | 停用 swap、網路、核心模組與資源上限沒有讀回 | D4 |
| 003 | 部分 | US2-1 沒有 etcd 客戶端、crictl、補全、swap、網路與核心模組 | D1 |
| 004 | 部分 | US2-1、US2-2；Alpine 無法達成 US2-2 | R2 |
| 005 | 有（US2-3） | | |
| 006 | 有（US2-4、US2-5） | 修補版本的定義見上 | D2 |
| 007 | 部分 | US3-1 只比對版本；virtctl、vcluster 沒有確認可執行 | D5 |
| 008 | 有（US3-2） | | |
| 009 | 部分 | krew 只在 Edge；bash 補全沒有 | D5 |
| 010 | 部分 | 只有 Edge 的「略過」，沒有建立成功的情境 | D5 |
| 011 | 有（US3-1） | 呼叫端覆寫只在 Edge | |
| 012 | 有（US3-3、US3-4） | | |
| 013 | 部分 | US1-3 只有 Docker 與 Podman，沒有工具與系統容器 | D3、D6 |
| 014 | 有（US3-5） | | |

**User scenarios cover primary flows**

- 舊的 `images` 在建置映像時取用 Docker、Podman、kubectl 與整組工具，但工具沒有建置映像的情境（D6）。

**Edge cases are identified**

- 沒有涵蓋：節點已有 kubectl 時單獨安裝或安裝整組工具（R1）、在 Alpine 指定別的次版本（R2）、次版本相同但修補版本不同（D2）。

**Dependencies and assumptions identified**

- kubectl 以哪一個為準仍標為待確認，會影響 FR-003、FR-007、FR-008 與 FR-012，要在 plan 前決定（R1）。
- 「沒有要留給 plan 的項目」不正確：預設的 Kubernetes 次版本、第三方套件庫與簽章金鑰都由 plan 決定（D7）。

### 成立的項目與判斷依據

- 無實作細節（兩項）：Docker、CRI-O、krew 等是要安裝的對象本身。
- 使用者價值；非技術讀者（以 001 定義的使用者能讀懂為準）；必填章節完整；沒有 [NEEDS CLARIFICATION]。
- 成功標準（可衡量、不含技術、可達成三項）：SC-001 到 SC-005 都可計數，並有對應的 FR。
- 範圍：建立叢集、加入節點與叢集元件明確排除。

### 與 constitution 和其他規格的一致性

- **FR-004 與 Alpine 的實際來源衝突**。查證：Alpine 3.25 community 只有 kubeadm、kubelet、kubectl 1.37.4 與 CRI-O 1.37.4；
  edge 是 1.38.0 與 CRI-O 1.37.5，次版本不一致。上游 `pkgs.k8s.io` 提供 deb，1.33 到 1.37 都有對應的 CRI-O；
  Alpine 格式的路徑回應 403。所以兩個發行版目前可共用的預設次版本是 1.37。
- **kubectl 的先後**：舊專案的節點套件裝在 `/usr/bin`，單獨安裝在 `/usr/local/bin`，通常後者會蓋過前者，節點因此可能用到不同版本。
- 002 FR-022：Alpine 的套件目前都在穩定版，不需要從 edge 取得。
- 原則 IX：從套件庫安裝的節點套件由簽章保證；直接下載的工具依 FR-014。查證：virtctl 沒有另外的校驗碼檔，與 Edge 一致。

### 建議修改：會改變或新增規則（待維護者決定）

- **R1（新增 FR-015，並改 FR-012、Edge、Assumptions）** 「主機已有節點套件的 kubectl 時，MUST 以它為準；單獨安裝 kubectl 或安裝整組工具時，
  kubectl MUST 標明『略過』並寫明現有版本，其他工具照裝。主機先有單獨安裝的 kubectl、之後才準備成節點時，MUST 移除單獨安裝的那一份並說明。」
  刪除 Assumptions 的待確認。
- **R2（FR-004）** 補上：「Alpine 只提供支援的穩定版套件庫內的次版本；指定其他次版本時依 FR-005 停止。Alpine 與 Ubuntu 的預設次版本 MUST 相同。」
  US2-2 的 Given 改為「全新的 Ubuntu VM」；新增情境：「**Given** 全新的 Alpine VM，**When** 指定套件庫沒有的次版本，
  **Then** 停止並列出可用的次版本，不改用 edge。」

### 建議修改：只補清楚定義或情境

- **D1（FR-003、US2-1、SC-002）** 「CRI-O MUST 執行中且開機自動啟動；kubelet MUST 設為開機自動啟動，加入叢集前反覆重新啟動屬於正常。」
  US2-1 加上：「crictl 可連到 CRI-O、etcd 客戶端可執行、kubectl 有補全、swap 為停用、IPv4 轉送與核心模組已生效，重開機後仍然如此。」
- **D2（FR-006）** 「次版本相同時 MUST 標明『略過』，不更動修補版本。」依據是 SC-003。
- **D3（FR-013）** 改為：「各執行環境要做的步驟依 `specs/002-linux-system-settings` 的 FR-025，宣告環境依 FR-026；
  載入核心模組與停用 swap 只在 VM 與實體機執行。」
- **D4（US1-1、US1-2）** 加上「Ubuntu 可使用 buildx；重開機後服務仍在執行」與「在完整系統上 swap 為停用，網路、核心模組與資源上限讀回為已生效」。
- **D5（US3 新增情境）** 「安裝 virtctl、vcluster 後都可執行」；「安裝 kubectl 後新登入的 bash 有補全」；
  「安裝 krew 後 root 與每個 `/home` 使用者都能執行」；「有服務管理程式與 podman 時，安裝 kind 後存在名為 kind 的容器網路」。
- **D6（US3 新增情境）** 「**Given** 正在建置映像，**When** 安裝 kubectl 或整組工具，**Then** 工具可執行，建立容器網路標明『略過』，整體回報成功。」
- **D7（Assumptions）** 「留給 plan 的項目：預設的 Kubernetes 次版本、第三方套件庫與簽章金鑰、資源上限的值。更換節點版本只更換套件，
  升級叢集的順序與排空節點由 `infra` 負責。」

### 建議的 plan-input.md 項目

- [constraint] 預設 Kubernetes 次版本要同時存在於 Alpine 穩定版套件庫與 Ubuntu 的上游套件庫，且兩邊都有相同次版本的 CRI-O
- [constraint] 第三方套件庫的簽章金鑰要固定指紋並比對
- [constraint] 實測沿用 002 的多案例功能，不另外建立一套
- [constraint] 維護工具只用 Python 標準函式庫
- [not-a-constraint] 舊的 images 取用 Docker、Podman、kubectl 與整組工具；這些腳本要標示供映像建置使用
- [not-a-constraint] 舊專案的附帶設定檔（crio.conf）另外下載；001 只發佈 `.sh`，要內嵌
