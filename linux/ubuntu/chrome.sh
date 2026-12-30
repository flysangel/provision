#!/usr/bin/env bash
# provision:summary 安裝 Google Chrome 與受管原則
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/apt-source.sh lib/user-settings.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/apt-source.sh"
. "$PROVISION_RUN_DIR/lib/user-settings.sh"

provision_require_root
provision_no_args "$@"
[[ -z ${PROVISION_CHROME_IGNORE_CERT_ERRORS:-} || $PROVISION_CHROME_IGNORE_CERT_ERRORS == yes ]] ||
  provision_die "PROVISION_CHROME_IGNORE_CERT_ERRORS 只接受 yes"
provision_value PROVISION_WAIT_TIMEOUT >/dev/null
provision_user_settings_check
provision_apt_source_check google-chrome
provision_user_settings_check_running chrome

# 到這裡為止不改動系統
flag=--ignore-certificate-errors
# 套件的兩個選單項目
entries=(google-chrome com.google.Chrome)
changed=0
note_change() {
  [[ $PROVISION_CHANGED == 0 ]] || changed=1
}

# 在 /usr/local 放入帶旗標的複本，它優先於套件的檔案，套件更新後仍有效
add_flag() {
  local name source content
  for name in "${entries[@]}"; do
    source=/usr/share/applications/$name.desktop
    [[ -f $source ]] || provision_die "找不到 Chrome 的選單項目 $source"
    # 每一個 Exec 都要加上，包含 [Desktop Action] 的項目；放在程式之後、%U 之前
    content=$(sed -E "s|^Exec=[^[:space:]]+|& $flag|" "$source")
    [[ $content == *"$flag"* ]] || provision_die "$source 沒有可加上旗標的 Exec"
    provision_write_file "/usr/local/share/applications/$name.desktop" 0644 <<<"$content"
    note_change
  done
  echo "警告：從選單開啟的 Chrome 不再檢查網站憑證，無法發現假冒的網站；不帶 PROVISION_CHROME_IGNORE_CERT_ERRORS 再執行一次就恢復檢查"
}

# 只移除帶旗標的複本，不動主機上其他的同名檔案
remove_flag() {
  local name file removed=false
  for name in "${entries[@]}"; do
    file=/usr/local/share/applications/$name.desktop
    if [[ -f $file ]] && grep -qF -e "$flag" "$file"; then
      rm -f "$file"
      removed=true
    fi
  done
  if $removed; then
    changed=1
    echo "說明：從選單開啟的 Chrome 已恢復檢查網站憑證"
  fi
}

# provision_user_settings 的寫入函式，參數是 <使用者> <家目錄>；有這個空檔就不顯示首次執行的畫面
write_chrome_settings() {
  provision_user_write "$1" "$2/.config/google-chrome/First Run" </dev/null
}

# 要在安裝之前寫入，套件才不會自行加入沒有比對過金鑰的來源
provision_write_file /etc/default/google-chrome 0644 <<'EOF'
repo_add_once="false"
repo_reenable_on_distupgrade="false"
EOF
note_change
provision_apt_source_add google-chrome
note_change
_provision_is_installed google-chrome-stable || changed=1
provision_install google-chrome-stable

# 清單的唯一定義；增減要先修改 005 的 spec
provision_write_file /etc/opt/chrome/policies/managed/provision.json 0644 <<'EOF'
{
  "DefaultBrowserSettingEnabled": true,
  "MetricsReportingEnabled": false,
  "PromotionsEnabled": false,
  "HideWebStoreIcon": true,
  "ExtensionInstallForcelist": [
    "bgnkhhnnamicmpeenaelnjfhikgbkllg"
  ]
}
EOF
note_change

if [[ ${PROVISION_CHROME_IGNORE_CERT_ERRORS:-} == yes ]]; then
  add_flag
else
  remove_flag
fi

provision_user_settings Chrome write_chrome_settings '' .config/google-chrome
note_change

version=$(dpkg-query -W -f '${Version}' google-chrome-stable)
if ((changed)); then
  provision_ok "已設定 Google Chrome $version"
else
  provision_skip "Google Chrome $version 已是預期的狀態"
fi
