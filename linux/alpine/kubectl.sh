#!/usr/bin/env bash
# provision:summary 安裝固定版本的 kubectl 與 bash 補全；已有節點套件的 kubectl 時略過
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/tools.sh lib/kubectl.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/tools.sh"
. "$PROVISION_RUN_DIR/lib/kubectl.sh"

provision_require_root
provision_no_args "$@"

# /usr/local/bin 在 PATH 較前面，另外安裝會蓋過節點的版本
if provision_kubectl_packaged; then
  version=$(/usr/bin/kubectl version --client 2>/dev/null | sed -n 's/^Client Version: *//p') || version=
  provision_skip "已有節點套件的 kubectl（${version:-無法判斷}），不另外安裝"
  exit 0
fi

provision_tool_install kubectl
provision_kubectl_completion /usr/local/bin/kubectl
if [[ $PROVISION_CHANGED == 1 ]]; then
  provision_ok "已設定 kubectl 的 bash 補全"
else
  provision_skip "kubectl 的 bash 補全已是預期內容"
fi
