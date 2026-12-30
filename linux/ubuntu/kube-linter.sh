#!/usr/bin/env bash
# provision:summary 安裝 kube-linter
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/tools.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/tools.sh"

provision_require_root
provision_no_args "$@"
provision_tool_install kube-linter
