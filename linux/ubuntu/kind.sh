#!/usr/bin/env bash
# provision:summary 安裝 kind；已有 Podman 時另建立名為 kind 的容器網路
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/tools.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/tools.sh"

# 22.04 的 podman 寫出的 cniVersion，它自己的網路外掛不支援，容器不能使用這個網路。
# 有改動時 PROVISION_CHANGED 為 1
fix_cni_version() {
  local file=/etc/cni/net.d/kind.conflist content
  PROVISION_CHANGED=0
  [[ $(. /etc/os-release && echo "$VERSION_ID") == 22.04 ]] || return 0
  [[ -f $file ]] || provision_die "找不到 $file"
  grep -Eq '"cniVersion": *"1\.0\.0"' "$file" || return 0
  content=$(sed -E 's/("cniVersion": *)"1\.0\.0"/\1"0.4.0"/' "$file")
  provision_write_file "$file" "$(stat -c %a "$file")" <<<"$content"
  podman network inspect kind >/dev/null || provision_die "修改後無法讀取 kind 容器網路"
}

provision_require_root
provision_no_args "$@"

provision_tool_install kind

if [[ $(provision_environment) == none ]]; then
  provision_skip "沒有服務管理程式，不建立 kind 容器網路"
elif ! command -v podman >/dev/null; then
  provision_skip "沒有安裝 podman，不建立 kind 容器網路"
elif podman network exists kind; then
  # 上次可能在建立後、修改前中斷
  fix_cni_version
  if [[ $PROVISION_CHANGED == 1 ]]; then
    provision_ok "已把 kind 容器網路的 cniVersion 改為 0.4.0"
  else
    provision_skip "kind 容器網路已存在"
  fi
else
  podman network create kind >/dev/null || provision_die "建立 kind 容器網路失敗"
  podman network exists kind || provision_die "建立後找不到 kind 容器網路"
  fix_cni_version
  provision_ok "已建立 kind 容器網路"
fi
