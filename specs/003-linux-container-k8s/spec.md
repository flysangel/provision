# Feature Specification: Linux 容器與 Kubernetes 工具

**Feature Branch**: `003-linux-container-k8s`

**Created**: 2026-12-29

**Status**: Draft

**Input**: User description: "在 Alpine 與 Ubuntu 上安裝容器引擎、Kubernetes 節點套件與 Kubernetes 工具；內容依 2026-12-29 維護者確認的決定摘要。"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - 安裝容器引擎 (Priority: P1)

執行的人在主機上安裝 Docker 或 Podman 後即可執行容器；`images` 在建置映像時也能裝好同樣的軟體。

**Why this priority**: 其他工具與下游映像都建立在容器引擎之上。

**Independent Test**: 在每個支援版本的完整系統上安裝並執行一個容器；在映像建置中安裝並檢查軟體、設定檔與輸出。

**Acceptance Scenarios**:

1. **Given** 全新的 Alpine 或 Ubuntu 主機，**When** 安裝 Docker，**Then** 服務已啟動、開機會自動啟動，且能執行容器與使用 Compose；
   Ubuntu 另可使用 buildx。重開機後服務仍在執行。
2. **Given** 全新的主機，**When** 安裝 Podman，**Then** 能執行容器，且 skopeo、buildah、catatonit 可用；
   在完整系統上 swap 為停用，網路、核心模組與資源上限讀回為已生效。
3. **Given** 正在建置映像（沒有服務管理程式），**When** 安裝 Docker 或 Podman，**Then** 軟體與設定檔都已就位，
   啟動服務、載入核心模組與停用 swap 等步驟標明「略過」。
4. **Given** 系統容器，**When** 安裝 Docker 或 Podman，**Then** 軟體與設定檔都已就位、服務照常啟動，
   載入核心模組與停用 swap 標明「略過」。

---

### User Story 2 - 準備 Kubernetes 節點 (Priority: P1)

執行的人把主機準備成 Kubernetes 節點。預設使用這一版 provision 驗證過的 Kubernetes 次版本，也可以指定別的，
以便加入既有叢集。

**Why this priority**: 建立叢集與加入節點都依賴它，版本對不上會影響整個叢集。

**Independent Test**: 在全新 VM 上分別以預設版本、指定版本、不存在的版本執行；再於已裝別的次版本的節點上重跑。

**Acceptance Scenarios**:

1. **Given** 全新的 VM，**When** 不指定版本執行，**Then** 裝好這一版 provision 固定的 Kubernetes 次版本與相同次版本的 CRI-O。
   CRI-O 執行中、kubelet 設為開機自動啟動，crictl 可連到 CRI-O，etcd 客戶端可執行，kubectl 有補全，swap 為停用，
   IPv4 轉送與核心模組已生效；重開機後仍然如此。
2. **Given** 全新的 Ubuntu VM，**When** 指定另一個可取得的次版本，**Then** 裝好指定的次版本與對應的 CRI-O。
3. **Given** 套件庫沒有指定的版本，或沒有相同次版本的 CRI-O，**When** 執行，**Then** 停止並回報失敗，不改用其他版本。
4. **Given** 節點已裝別的次版本，**When** 不指定版本執行，**Then** 停止並說明目前與預設的版本，節點不變。
5. **Given** Ubuntu 節點已裝別的次版本，**When** 明確指定要裝的版本，**Then** 更換成指定的版本。
6. **Given** 全新的 Alpine VM，**When** 指定套件庫沒有的次版本，**Then** 停止並列出可用的次版本，不改用 edge。
7. **Given** 節點的次版本與預設相同，但套件庫有較新的修補版本，**When** 不指定版本重跑，**Then** 標明「略過」，節點的版本不變。

---

### User Story 3 - 安裝 Kubernetes 工具 (Priority: P2)

執行的人逐一安裝需要的工具，或一次安裝整組常用工具；兩個發行版得到相同的版本。

**Why this priority**: 操作叢集需要這些工具，但不影響節點本身運作。

**Independent Test**: 在兩個發行版各裝一次整組工具與其餘單項工具，比對版本；再於已有舊版本的機器上重跑。

**Acceptance Scenarios**:

1. **Given** 全新的 Alpine 與 Ubuntu，**When** 用同一版 provision 安裝同一個工具，**Then** 兩邊的工具版本相同。
2. **Given** 全新的機器，**When** 安裝整組工具，**Then** kind、kubectl、krew、kustomize、kube-linter、helm、hadolint 都可執行。
3. **Given** 已是目標版本，**When** 重跑，**Then** 標明「略過」。
4. **Given** 已有別的版本，**When** 執行，**Then** 換成目標版本，輸出寫明原本的版本，且不留下備份。
5. **Given** 下載的檔案與校驗碼不符，**When** 安裝，**Then** 停止並回報失敗，原有的安裝不變。
6. **Given** 全新的機器，**When** 安裝 virtctl 與 vcluster，**Then** 兩者都可執行。
7. **Given** 已安裝 kubectl，**When** 以新的 bash 登入，**Then** 有 kubectl 補全。
8. **Given** 有多個 `/home` 使用者的機器，**When** 安裝 krew，**Then** root 與每個 `/home` 使用者重新登入後都能執行。
9. **Given** 有服務管理程式與 podman 的機器，**When** 安裝 kind，**Then** 存在名為 kind 的容器網路。
10. **Given** 正在建置映像，**When** 安裝 kubectl 或整組工具，**Then** 工具可執行，建立容器網路標明「略過」，整體回報成功。
11. **Given** 已準備成 Kubernetes 節點的主機，**When** 安裝 kubectl 或整組工具，**Then** 節點的 kubectl 不變，該項標明「略過」並寫明現有版本，
    其他工具照裝。
12. **Given** 已單獨安裝 kubectl 的主機，**When** 準備成 Kubernetes 節點，**Then** 移除單獨安裝的那一份並說明，之後執行的是節點套件的 kubectl。

### Edge Cases

- 主機沒有 podman 或沒有服務管理程式時安裝 kind：照裝 kind，建立容器網路的步驟標明「略過」。
- 呼叫端嘗試指定 Kubernetes 節點以外的工具版本：不支援；要換版本就換 provision 的版本。
- 整組工具中任一個安裝失敗：停止並回報失敗。
- 上游沒有提供校驗碼的工具（例如 virtctl）：使用自行量測並寫明的值比對。
- 新增 `/home` 使用者後重跑 krew：為新使用者安裝，既有且版本相同的使用者標明「略過」。
- 加入叢集前 kubelet 反覆重新啟動：屬於正常，不視為失敗。
- 在 Alpine 指定套件庫沒有的 Kubernetes 次版本：停止並回報失敗，不改用 edge。

## Requirements *(mandatory)*

### Functional Requirements

**容器引擎**

- **FR-001**: 系統 MUST 能在 Alpine 與 Ubuntu 上安裝 Docker 與 Compose，並啟動服務且設為開機啟動；Ubuntu MUST 另含 buildx。
- **FR-002**: 系統 MUST 能在 Alpine 與 Ubuntu 上安裝 Podman、skopeo、buildah 與 catatonit；在完整系統上 MUST 另外停用 swap、
  設定網路、核心模組與系統資源上限。

**Kubernetes 節點**

- **FR-003**: 系統 MUST 能在 Alpine 與 Ubuntu 上安裝 CRI-O、kubeadm、kubelet、kubectl 與 etcd 客戶端，
  設定 CRI-O 與 crictl、停用 swap、設定網路與核心模組、提供 kubectl 補全，並啟用服務。
  CRI-O MUST 執行中且開機自動啟動；kubelet MUST 設為開機自動啟動，加入叢集前反覆重新啟動屬於正常。
- **FR-004**: 每版 provision MUST 固定一個驗證過的 Kubernetes 次版本作為預設，呼叫端 MUST 可指定別的次版本。
  Alpine 與 Ubuntu 的預設次版本 MUST 相同。Alpine 只提供支援的穩定版套件庫內的次版本；指定其他次版本時依 FR-005 停止。
- **FR-005**: 套件庫沒有要裝的版本，或 CRI-O 與 Kubernetes 的次版本不一致時，MUST 停止並回報失敗。
- **FR-006**: 節點已裝別的次版本時 MUST 停止並說明；只有呼叫端明確指定要裝的版本時才更換。
  次版本相同時 MUST 標明「略過」，不更動修補版本。

**Kubernetes 工具**

- **FR-007**: 系統 MUST 能在 Alpine 與 Ubuntu 上個別安裝 kind、kubectl、krew、kustomize、kube-linter、helm、hadolint、virtctl 與 vcluster。
- **FR-008**: 系統 MUST 能一次安裝 kind、kubectl、krew、kustomize、kube-linter、helm 與 hadolint。
- **FR-009**: 安裝 kubectl 時 MUST 設定 bash 補全；krew MUST 為 root 與每個 `/home` 使用者安裝並設定執行路徑。
- **FR-010**: 有服務管理程式與 podman 時，安裝 kind MUST 建立名為 kind 的容器網路；否則 MUST 標明「略過」。

**版本與環境**

- **FR-011**: Kubernetes 節點套件以外，固定版本的工具 MUST 只在一處定版本，Alpine 與 Ubuntu MUST 安裝同一版，
  呼叫端 MUST NOT 覆寫。
- **FR-012**: 已是目標版本時 MUST 標明「略過」；是別的版本時 MUST 換成目標版本並寫明原本的版本，不留備份。
  Kubernetes 節點套件依 FR-006，主機已有節點套件的 kubectl 時依 FR-015。
- **FR-013**: 各執行環境要做的步驟 MUST 依 `specs/002-linux-system-settings` 的 FR-025，宣告的環境依它的 FR-026；
  載入核心模組與停用 swap 只在 VM 與實體機執行。沒有服務管理程式的環境（例如建置映像時）MUST 照樣安裝軟體與設定檔，
  不做的步驟標明「略過」。
- **FR-014**: 直接下載的檔案 MUST 固定版本並比對校驗碼，比對通過前 MUST NOT 更動原有的安裝。
- **FR-015**: 主機已有節點套件的 kubectl 時，MUST 以它為準；單獨安裝 kubectl 或安裝整組工具時，kubectl MUST 標明「略過」並寫明現有版本，
  其他工具照裝。主機先有單獨安裝的 kubectl、之後才準備成節點時，MUST 移除單獨安裝的那一份並說明。

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 在每個支援版本的全新主機上，安裝 Docker 或 Podman 後 100% 能成功執行一個容器。
- **SC-002**: 以預設版本準備的節點，CRI-O 與 Kubernetes 的次版本 100% 一致，且重開機後 CRI-O 執行中、kubelet 仍會自動啟動。
- **SC-003**: 在運作中的節點上不指定版本重跑時，Kubernetes 版本被更動的次數為 0。
- **SC-004**: 用同一版 provision 在 Alpine 與 Ubuntu 安裝的每個固定版本工具，版本 100% 相同（依 FR-015 略過的 kubectl 除外）。
- **SC-005**: 校驗碼不符的下載 100% 被拒絕，且原有安裝不受影響。

## Assumptions

- 依賴 `specs/001-access-release-verify`（取用、版本、實測方式）與 `specs/002-linux-system-settings`
  （基礎系統、套件來源、停用 swap、網路設定）。
- 建立叢集、加入節點與安裝叢集元件不在範圍內，由 `infra` 負責。
- 更換節點版本只更換套件；升級叢集的順序與排空節點由 `infra` 負責。
- 留給 plan 的項目：預設的 Kubernetes 次版本、第三方套件庫與簽章金鑰、資源上限的值。
- 沒有延後決定的項目。
