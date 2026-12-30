#!/usr/bin/env bash
# provision:summary 安裝 Lens
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/apt-source.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/apt-source.sh"

provision_require_root
provision_no_args "$@"
provision_apt_source_check lens

# 上游的套件庫只提供最新版；已安裝時不升級
provision_apt_source_add lens
changed=$PROVISION_CHANGED
_provision_is_installed lens || changed=1
provision_install lens

version=$(dpkg-query -W -f '${Version}' lens)
if ((changed)); then
  provision_ok "已安裝 Lens $version"
else
  provision_skip "Lens 已安裝，版本 $version"
fi
