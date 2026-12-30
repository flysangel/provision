#!/usr/bin/env bash
# provision:summary 安裝 LibreOffice 與正體中文介面、說明
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

# 版本隨 Ubuntu 的套件庫；介面語言跟隨桌面的語系
packages=(libreoffice libreoffice-l10n-zh-tw libreoffice-help-zh-tw libreoffice-gtk3)
changed=false
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || changed=true
done
provision_install "${packages[@]}"

version=$(dpkg-query -W -f '${Version}' libreoffice)
if $changed; then
  provision_ok "已安裝 LibreOffice $version"
else
  provision_skip "LibreOffice 已安裝，版本 $version"
fi
