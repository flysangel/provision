#!/usr/bin/env bash
# provision:summary 安裝 XFCE、遠端桌面、注音輸入法與 Firefox
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/account.sh lib/user-settings.sh lib/apt-source.sh lib/desktop.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/account.sh"
. "$PROVISION_RUN_DIR/lib/user-settings.sh"
. "$PROVISION_RUN_DIR/lib/apt-source.sh"
. "$PROVISION_RUN_DIR/lib/desktop.sh"

provision_require_root
provision_no_args "$@"
provision_desktop_check
provision_user_settings_check
provision_apt_source_check mozilla
provision_user_settings_check_running xfce4-session xfconfd xfce4-panel fcitx5

# 到這裡為止不改動系統。不論成功或中途失敗，提醒都在整趟輸出的最後
trap provision_desktop_reminder EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

changed=0
note_change() {
  [[ $PROVISION_CHANGED == 0 ]] || changed=1
}

# 已安裝的 Firefox 是否來自 Mozilla；Ubuntu 的同名套件只會改裝 snap，版本含 snap
firefox_is_from_mozilla() {
  local version policy
  _provision_is_installed firefox || return 1
  version=$(dpkg-query -W -f '${Version}' firefox) || return 1
  [[ $version != *snap* ]] || return 1
  policy=$(LC_ALL=C apt-cache policy firefox) || return 1
  # *** 之後、下一個版本之前的各行是已安裝版本的來源
  awk '
    $1 == "***" { installed = 1; next }
    $2 ~ /^-?[0-9]+$/ { installed = 0 }
    installed && $2 ~ /^https?:\/\/packages\.mozilla\.org\// { found = 1 }
    END { exit !found }
  ' <<<"$policy"
}

install_firefox() {
  local timeout version
  provision_apt_source_add mozilla
  note_change
  # Ubuntu 的 firefox 版本是 1:1snap1，比 Mozilla 的高；優先順序 1000 才允許換成較低的版本
  provision_write_file /etc/apt/preferences.d/provision-mozilla 0644 <<'EOF'
# 由 provision 的 xfce.sh 產生：Firefox 只取自 Mozilla，不使用會改裝 snap 的 Ubuntu 套件
Package: firefox*
Pin: origin packages.mozilla.org
Pin-Priority: 1000

Package: firefox
Pin: release o=Ubuntu
Pin-Priority: -1
EOF
  note_change

  if ! firefox_is_from_mozilla || ! _provision_is_installed firefox-l10n-zh-tw; then
    version=$(dpkg-query -W -f '${Version}' firefox 2>/dev/null) || version=
    if [[ $version == *snap* ]]; then
      echo "說明：Firefox 改用 Mozilla 的套件；已安裝的 snap 版本與它的設定不會移除"
    fi
    timeout=$(provision_value PROVISION_WAIT_TIMEOUT) || exit 1
    # provision_install 會略過已安裝的同名套件，所以直接安裝；套件清單已由 provision_apt_source_add 更新
    provision_apt_get "$timeout" install --no-install-recommends --allow-downgrades firefox firefox-l10n-zh-tw ||
      provision_die "安裝 Firefox 失敗"
    changed=1
  fi
  firefox_is_from_mozilla || provision_die "已安裝的 Firefox 不是來自 packages.mozilla.org"
  _provision_is_installed firefox-l10n-zh-tw || provision_die "套件沒有安裝成功：firefox-l10n-zh-tw"
}

# 印出一個螢幕的純色背景：color-style 0 是單色，image-style 0 是不用圖檔
backdrop() {
  cat <<EOF
      <property name="monitor$1" type="empty">
        <property name="workspace0" type="empty">
          <property name="color-style" type="int" value="0"/>
          <property name="image-style" type="int" value="0"/>
          <property name="rgba1" type="array">
            <value type="double" value="0.13"/>
            <value type="double" value="0.23"/>
            <value type="double" value="0.33"/>
            <value type="double" value="1"/>
          </property>
        </property>
      </property>
EOF
}

# provision_user_settings 的寫入函式，參數是 <使用者> <家目錄>
write_xfce_settings() {
  local user=$1 home=$2 channels=$2/.config/xfce4/xfconf/xfce-perchannel-xml font='Noto Sans Mono CJK TC 12' content name
  provision_user_write "$user" "$home/.config/xfce4/helpers.rc" <<'EOF'
WebBrowser=firefox
TerminalEmulator=xfce4-terminal
EOF

  # 22.04 的 xfce4-terminal 讀 terminalrc，1.1 起改用 xfconf；兩個都寫，內容一致
  provision_user_write "$user" "$home/.config/xfce4/terminal/terminalrc" <<EOF
[Configuration]
FontName=$font
FontUseSystem=FALSE
UseDefaultWorkingDir=TRUE
DefaultWorkingDir=$home
EOF
  provision_user_write "$user" "$channels/xfce4-terminal.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>

<channel name="xfce4-terminal" version="1.0">
  <property name="font-name" type="string" value="$font"/>
  <property name="font-use-system" type="bool" value="false"/>
  <property name="use-default-working-dir" type="bool" value="true"/>
  <property name="default-working-dir" type="string" value="$home"/>
</channel>
EOF

  # 設定依螢幕名稱分開：遠端桌面（xorgxrdp）預期是 rdp0，由實測案例的 xrandr 確認；
  # 其他是沒有名稱的螢幕與 VM 本機的畫面
  content='<?xml version="1.0" encoding="UTF-8"?>

<channel name="xfce4-desktop" version="1.0">
  <property name="backdrop" type="empty">
    <property name="screen0" type="empty">'
  for name in rdp0 0 Virtual-1; do
    content+=$'\n'$(backdrop "$name")
  done
  content+='
    </property>
  </property>
</channel>'
  provision_user_write "$user" "$channels/xfce4-desktop.xml" <<<"$content"
}

provision_desktop_baseline provision_run ubuntu/baseline.sh
provision_desktop_packages xfce
note_change
install_firefox
provision_desktop_system
note_change
provision_desktop_user
note_change
provision_desktop_input_settings
note_change
provision_user_settings XFCE write_xfce_settings .config/provision/xfce-incomplete .config/xfce4
note_change
provision_desktop_start startxfce4
note_change

firefox_version=$(dpkg-query -W -f '${Version}' firefox)
if ((changed)); then
  provision_ok "已設定 XFCE 桌面，Firefox $firefox_version"
else
  provision_skip "XFCE 桌面已是預期的狀態，Firefox $firefox_version"
fi
