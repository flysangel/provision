#!/usr/bin/env bash
# provision:summary 安裝可遠端登入的 LXQt 桌面、注音輸入法與勾選安裝器
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/account.sh lib/user-settings.sh lib/desktop.sh lib/desktop-installer.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/account.sh"
. "$PROVISION_RUN_DIR/lib/user-settings.sh"
. "$PROVISION_RUN_DIR/lib/desktop.sh"
. "$PROVISION_RUN_DIR/lib/desktop-installer.sh"

# 到 trap 為止不改動系統
provision_require_root
provision_no_args "$@"
provision_desktop_check
provision_user_settings_check
provision_user_settings_check_running lxqt-session pcmanfm-qt lxqt-panel fcitx5

# 不論成功或中途失敗，提醒都在整趟輸出的最後
trap provision_desktop_reminder EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

changed=false
note_change() {
  ((PROVISION_CHANGED == 0)) || changed=true
}

# provision_user_settings 的寫入函式，參數是 <使用者> <家目錄>
write_lxqt_settings() {
  local user=$1 config=$2/.config file

  # 沒有指定視窗管理員時，第一次登入會停在工作階段程式
  provision_user_write "$user" "$config/lxqt/session.conf" <<'EOF'
[General]
window_manager=openbox
EOF

  # Adwaita 由 GTK 3（fcitx5-frontend-gtk3 的相依）帶入，不必另裝圖示主題。
  # 字型用 Qt 5 的 10 欄格式，Qt 6 也能讀；反過來 Qt 5 讀不了 Qt 6 的格式。含逗號所以要加引號
  provision_user_write "$user" "$config/lxqt/lxqt.conf" <<'EOF'
[General]
icon_theme=Adwaita

[Qt]
font="Noto Sans CJK TC,11,-1,5,50,0,0,0,0,0"
EOF

  provision_user_write "$user" "$config/lxqt/panel.conf" <<'EOF'
[General]
panels=panel1

[panel1]
alignment=-1
desktop=0
hidable=false
iconSize=22
lineCount=1
panelSize=32
plugins=mainmenu, quicklaunch, taskbar, tray, statusnotifier, worldclock
position=Bottom
width=100
width-percent=true

[mainmenu]
type=mainmenu

[quicklaunch]
apps\1\desktop=/usr/share/applications/pcmanfm-qt.desktop
apps\2\desktop=/usr/share/applications/qterminal.desktop
apps\size=2
type=quicklaunch

[taskbar]
type=taskbar

[tray]
type=tray

[statusnotifier]
type=statusnotifier

[worldclock]
type=worldclock
EOF

  # 這個檔案不在判斷路徑內，所以自己處理已有設定的情況
  file=$config/pcmanfm-qt/lxqt/settings.conf
  if [[ -e $file || -L $file ]]; then
    if [[ ${PROVISION_RESET_SETTINGS:-} != yes ]]; then
      provision_skip "$user 已有檔案管理員的設定，不更動"
      return
    fi
    printf '警告：重設 %s 的檔案管理員設定，將取代全部內容：%s\n' "$user" "$file"
  fi
  provision_user_write "$user" "$file" <<'EOF'
[System]
Terminal=qterminal
EOF
}

provision_desktop_baseline provision_run ubuntu/baseline.sh
provision_desktop_packages lxqt
note_change
provision_desktop_installer_install
note_change
provision_desktop_system
note_change
provision_desktop_user
note_change
provision_user_settings LXQt write_lxqt_settings .config/provision/lxqt-incomplete .config/lxqt
note_change
provision_desktop_input_settings
note_change
provision_desktop_start startlxqt
note_change

if $changed; then
  # shellcheck disable=SC2154 # 由 provision_desktop_check 設定
  provision_ok "LXQt 桌面已就位；遠端桌面使用者是 $provision_rdp_user"
else
  provision_skip "LXQt 桌面已是預期的狀態"
fi
