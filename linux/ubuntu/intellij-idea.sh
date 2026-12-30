#!/usr/bin/env bash
# provision:summary 安裝 IntelliJ IDEA
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/desktop-apps.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/desktop-apps.sh"

provision_require_root
provision_no_args "$@"

# 內附的 Java 執行環境開啟視窗與繪製文字需要的函式庫
provision_install libx11-6 libxext6 libxi6 libxrender1 libxtst6 libxrandr2 libfreetype6 fontconfig libdbus-1-3

provision_desktop_app_install intellij-idea
installed=$PROVISION_CHANGED

icon=/opt/intellij-idea/bin/idea.svg
[[ -f $icon ]] || icon=/opt/intellij-idea/bin/idea.png
provision_desktop_app_menu intellij-idea.desktop <<EOF
[Desktop Entry]
Type=Application
Name=IntelliJ IDEA
Exec=/opt/intellij-idea/bin/idea %f
Icon=$icon
StartupWMClass=jetbrains-idea
Categories=Development;IDE;
Terminal=false
EOF

# 軟體有改動時，上面已回報成功
if [[ $installed == 0 && $PROVISION_CHANGED == 1 ]]; then
  provision_ok "已寫入 IntelliJ IDEA 的選單項目"
fi
