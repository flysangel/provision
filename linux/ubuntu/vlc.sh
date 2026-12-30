#!/usr/bin/env bash
# provision:summary 安裝 VLC 媒體播放器
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

# 不安裝建議套件，所以逐一列出：播放（base）、視窗介面（qt）、影像輸出（video-output）、
# 中文介面（l10n）；聲音輸出的外掛在 base 內
packages=(vlc vlc-plugin-base vlc-plugin-qt vlc-plugin-video-output vlc-l10n)
installed=false
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || installed=true
done
provision_install "${packages[@]}"

version=$(dpkg-query -W -f '${Version}' vlc) || provision_die "讀不出 VLC 的版本"
if $installed; then
  provision_ok "已安裝 VLC $version"
else
  provision_skip "VLC 已安裝，版本 $version"
fi
