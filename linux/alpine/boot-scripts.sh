#!/usr/bin/env bash
# provision:summary 啟用開機腳本服務
# provision:environments system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

if [[ $(provision_environment) == none ]]; then
  provision_skip "沒有服務管理程式，不啟用開機腳本服務"
  exit 0
fi

# OpenRC 的 local 服務在開機時執行 /etc/local.d/*.start
if [[ -L /etc/runlevels/default/local || -L /etc/runlevels/boot/local ]] &&
  rc-service --quiet local status >/dev/null 2>&1; then
  provision_skip "local 服務已設為開機啟動且執行中"
else
  provision_service local
  provision_ok "已啟用開機腳本服務；開機時執行 /etc/local.d/ 內可執行的 *.start"
fi
