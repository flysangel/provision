#!/usr/bin/env bash
# provision:summary 安裝 kind；已有 Podman 時另建立名為 kind 的容器網路
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/tools.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/tools.sh"

provision_require_root
provision_no_args "$@"

provision_tool_install kind

if [[ $(provision_environment) == none ]]; then
  provision_skip "沒有服務管理程式，不建立 kind 容器網路"
elif ! command -v podman >/dev/null; then
  provision_skip "沒有安裝 podman，不建立 kind 容器網路"
elif podman network exists kind; then
  provision_skip "kind 容器網路已存在"
else
  podman network create kind >/dev/null || provision_die "建立 kind 容器網路失敗"
  podman network exists kind || provision_die "建立後找不到 kind 容器網路"
  provision_ok "已建立 kind 容器網路"
fi
