#!/usr/bin/env bash
# provision:summary 安裝 gpicview 圖片檢視器
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

# 沒有 adwaita-icon-theme 時，工具列的圖示是空白的
packages=(gpicview adwaita-icon-theme)
changed=false
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || changed=true
done
provision_install "${packages[@]}"

version=$(dpkg-query -W -f '${Version}' gpicview)
if $changed; then
  provision_ok "已安裝 gpicview $version"
else
  provision_skip "gpicview 已安裝，版本 $version"
fi
