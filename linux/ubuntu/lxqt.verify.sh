#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

# 重開機後服務可能還在啟動
retry() {
  local _
  for _ in {1..60}; do
    ! "$@" || return 0
    sleep 1
  done
  return 1
}

digest() {
  sha256sum "$1" | cut -d' ' -f1
}

installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

environment=$PROVISION_TEST_ENVIRONMENT
case=$PROVISION_TEST_CASE
stage=$PROVISION_TEST_STAGE
out=$PROVISION_TEST_OUTPUT
first=$out/run-1.txt
second=$out/run-2.txt
runs=("$out"/run-*.txt)
marker='WARNING: default password'
tls_key=/etc/ssl/private/ssl-cert-snakeoil.key
tls_certificate=/etc/ssl/certs/ssl-cert-snakeoil.pem
rsa_key=/etc/xrdp/rsakeys.ini

# 1. 在改動系統之前停止
if [[ $case == root-user || $case == system-user ]]; then
  for file in "${runs[@]}"; do
    grep -q '^錯誤：PROVISION_RDP_USER ' "$file" || fail "$file 沒有說明使用者名稱的問題"
  done
  ! getent passwd bigred >/dev/null || fail "已建立 bigred"
  ! installed xrdp || fail "已安裝 xrdp"
  [[ -z $(find /etc/profile.d -name 'provision-*') ]] || fail "已寫入 /etc/profile.d"
  echo "state: users=$(getent passwd | sha256sum)"
  exit
fi

# 2. 由同一個映像啟動的兩個容器，金鑰必須不同
if [[ $stage == image ]]; then
  for file in "$tls_key" "$tls_certificate" "$rsa_key"; do
    [[ -s $file ]] || fail "沒有產生 $file"
  done
  echo "differs: tls=$(digest "$tls_key")"
  echo "differs: rsa=$(digest "$rsa_key")"
  exit
fi

# 3. 輸出
for file in "${runs[@]}"; do
  case $case in
  image | given-default | default)
    [[ $(tail -n 1 "$file") == '提醒：bigred '* ]] || fail "$file 的最後一行不是提醒"
    ;;
  *) ! grep -q '^提醒：' "$file" || fail "$file 不應提醒" ;;
  esac
done
for name in PROVISION_RDP_PASSWORD PROVISION_BIGRED_PASSWORD PROVISION_CASE_PASSWORD; do
  value=${!name:-}
  # 公開預設值與使用者名稱相同，不能比對
  [[ -n $value && $value != bigred ]] || continue
  ! grep -qF -- "$value" "$out"/*.txt || fail "輸出含有 $name 的值"
done
grep -q '^成功：LXQt 桌面已就位' "$first" || fail "第一次執行沒有回報成功"
if [[ -e $second ]]; then
  if [[ $case == reset ]]; then
    grep -q '^成功：LXQt 桌面已就位' "$second" || fail "重設的第二次執行沒有回報成功"
  else
    ! grep -q '^成功：LXQt 桌面' "$second" || fail "第二次執行沒有改動，卻回報成功"
    grep -q '^略過：LXQt 桌面已是預期的狀態' "$second" || fail "第二次執行沒有標明略過"
  fi
fi

# 4. 套件（data-model.md「桌面套件」）
packages=(
  xrdp xorgxrdp xserver-xorg-core dbus-x11 dbus-user-session fonts-noto-cjk language-pack-zh-hant zenity
  fcitx5 fcitx5-chewing fcitx5-config-qt fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 fcitx5-frontend-qt5
  lxqt-core lxqt-policykit lxqt-theme-debian openbox qterminal
)
[[ $PROVISION_TEST_PLATFORM == ubuntu-22.04 ]] || packages+=(fcitx5-frontend-qt6)
for name in "${packages[@]}"; do
  installed "$name" || fail "沒有安裝 $name"
done
[[ -s /usr/share/icons/Adwaita/index.theme ]] || fail "沒有預設設定使用的圖示主題 Adwaita"
[[ $(readlink /etc/alternatives/x-session-manager) == /usr/bin/startlxqt ]] || fail "遠端登入的桌面不是 LXQt"

# 5. 勾選安裝器與隱藏的捷徑
applications=/usr/local/share/applications
version=0.0.0-dev
case $case in
custom) version=0.1.1 ;;
installer) version=9.9.1 ;;
esac
[[ $(</etc/provision/installer-version) == "$version" ]] || fail "安裝器的版本不是 $version"
hidden=(qterminal-drop vim debian-uxterm debian-xterm)
for name in "${hidden[@]}"; do
  grep -qxF 'Hidden=true' "$applications/$name.desktop" || fail "沒有隱藏捷徑 $name"
done

for file in /etc/X11/Xsession.d/21provision-desktop \
  /etc/xdg/autostart/provision-fcitx5.desktop /etc/xdg/autostart/provision-password.desktop \
  /usr/local/bin/provision-password-dialog /usr/local/sbin/provision-desktop-keys \
  /usr/local/bin/provision-installer /etc/provision/installer-version \
  "$applications"/{provision-installer,qterminal-drop,vim,debian-uxterm,debian-xterm}.desktop; do
  [[ -s $file ]] || fail "沒有 $file"
  echo "state: $file=$(stat -c %a "$file") $(digest "$file")"
done

# 6. 使用者與密碼
# password_is <使用者> <密碼>
password_is() {
  local program=/usr/local/sbin/provision-password-check
  [[ $1 == bigred ]] || program=/usr/local/sbin/provision-rdp-password-check
  "$program" --stdin <<<"$2"
}

users=(bigred)
[[ $case != custom ]] || users+=(alice)
for user in "${users[@]}"; do
  [[ " $(id -nG "$user") " == *' sudo '* ]] || fail "$user 不屬於 sudo 群組"
  echo "state: user=$(getent passwd "$user") $(id -nG "$user")"
done
[[ $case == custom ]] || ! getent passwd alice >/dev/null || fail "不應建立 alice"

case $case in
image | given-default) password_is bigred bigred || fail "bigred 的密碼不是公開預設值" ;;
default)
  expected=bigred
  [[ $stage != login ]] || expected=$PROVISION_CASE_PASSWORD
  password_is bigred "$expected" || fail "bigred 的密碼不符"
  ;;
existing)
  password_is bigred old-public-test-value || fail "bigred 的密碼改變了"
  [[ $(grep '^bigred:' /etc/shadow | cut -d: -f2) == "$(</var/lib/provision-case/bigred)" ]] ||
    fail "bigred 的密碼雜湊改變了"
  ;;
reset | installer) password_is bigred "$PROVISION_RDP_PASSWORD" || fail "bigred 的密碼不是指定的值" ;;
custom)
  password_is bigred "$PROVISION_BIGRED_PASSWORD" || fail "bigred 的密碼不符"
  password_is alice "$PROVISION_RDP_PASSWORD" || fail "alice 的密碼不符"
  ;;
esac
# default 在登入階段會改掉密碼
[[ $case == default ]] || echo "state: shadow=$(digest /etc/shadow)"

# 7. 使用者的預設設定
# check_settings <使用者> [檔案管理員的終端機]
check_settings() {
  local user=$1 terminal=${2:-qterminal} config=/home/$1/.config plugins name
  grep -qxF 'window_manager=openbox' "$config/lxqt/session.conf" || fail "$user 的視窗管理員不是 openbox"
  grep -qxF 'icon_theme=Adwaita' "$config/lxqt/lxqt.conf" || fail "$user 的圖示主題不符"
  grep -q '^font="Noto Sans CJK TC,' "$config/lxqt/lxqt.conf" || fail "$user 的字型不符"
  plugins=$(sed -n 's/^plugins=//p' "$config/lxqt/panel.conf")
  for name in mainmenu taskbar; do
    [[ ", $plugins," == *", $name,"* ]] || fail "$user 的面板沒有 $name"
    grep -qxF "type=$name" "$config/lxqt/panel.conf" || fail "$user 的面板沒有設定 $name"
  done
  grep -qxF "Terminal=$terminal" "$config/pcmanfm-qt/lxqt/settings.conf" || fail "$user 的終端機不是 $terminal"
  grep -qxF 'Name=chewing' "$config/fcitx5/profile" || fail "$user 的輸入法沒有注音"
  [[ ! -e $config/provision/lxqt-incomplete ]] || fail "$user 留下了未完成的標記"
  [[ -z $(find "$config" ! -user "$user") ]] || fail "$user 的設定有不屬於本人的檔案"
}

# 桌面會在登入後改寫這些檔案，所以登入後不檢查
if [[ $stage != login ]]; then
  for user in "${users[@]}"; do
    if [[ $case == existing ]]; then
      check_settings "$user" custom
    else
      check_settings "$user"
    fi
  done
fi
case $case in
existing)
  [[ $(find /home/dave/.config -type f -exec sha256sum {} + | sort) == "$(</var/lib/provision-case/dave)" ]] ||
    fail "dave 的設定改變了"
  for file in "${runs[@]}"; do
    for name in LXQt 輸入法; do
      grep -q "^略過：dave 已有 $name 的設定" "$file" || fail "$file 沒有標明略過 dave 的 $name"
    done
  done
  grep -q '^略過：bigred 已有檔案管理員的設定' "$first" || fail "沒有標明略過 bigred 的檔案管理員設定"
  ;;
reset)
  check_settings dave
  [[ ! -e /home/dave/.config/lxqt/custom.conf && ! -e /home/dave/.config/fcitx5/custom.conf ]] ||
    fail "dave 原本的設定仍在"
  for file in "${runs[@]}"; do
    for name in LXQt 輸入法; do
      grep -q "^警告：重設 dave 的 $name 設定.*/home/dave/.config/" "$file" || fail "$file 沒有警告重設 dave 的 $name"
    done
    grep -q '^警告：重設 dave 的檔案管理員設定' "$file" || fail "$file 沒有警告重設 dave 的檔案管理員"
  done
  ;;
esac

# 8. 服務與金鑰
if [[ $environment == container ]]; then
  for file in "${runs[@]}"; do
    for text in 不產生遠端桌面的金鑰 '不啟動 xrdp$' '不啟動 xrdp-sesman$'; do
      grep -q "^略過：.*$text" "$file" || fail "$file 沒有標明略過：$text"
    done
  done
  for file in "$tls_key" "$tls_certificate" "$rsa_key"; do
    [[ ! -e $file ]] || fail "映像留下了 $file"
  done
  echo "state: settings=$(find /home/*/.config -type f -exec sha256sum {} + | sort | sha256sum)"
  exit
fi

for name in xrdp xrdp-sesman; do
  retry systemctl is-active --quiet "$name" || fail "$name 沒有執行"
  systemctl is-enabled --quiet "$name" || fail "$name 沒有設為開機啟動"
done

# 以執行中的 xrdp 的身分與群組讀取；讀不到時連線會退回較弱的加密
xrdp_reads_key() {
  local pid status uid gid
  local -a groups options=(--clear-groups)
  pid=$(systemctl show -p MainPID --value xrdp)
  [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
  status=$(cat "/proc/$pid/status" 2>/dev/null) || return 1
  uid=$(awk '$1 == "Uid:" { print $3 }' <<<"$status")
  gid=$(awk '$1 == "Gid:" { print $3 }' <<<"$status")
  read -ra groups < <(sed -n 's/^Groups://p' <<<"$status") || return 1
  if ((${#groups[@]} > 0)); then
    options=(--groups "$(
      IFS=,
      echo "${groups[*]}"
    )")
  fi
  setpriv --reuid="$uid" --regid="$gid" "${options[@]}" test -r "$tls_key"
}
retry xrdp_reads_key || fail "執行中的 xrdp 讀不到 TLS 私鑰"
for file in "$tls_key" "$tls_certificate" "$rsa_key"; do
  [[ -s $file ]] || fail "沒有 $file"
  echo "state: $file=$(digest "$file")"
done

[[ $stage == login ]] || exit 0

# 9. 登入
# expect <登入名稱> <完整的一行>
expect() {
  grep -qxF -- "$2" "$out/login-$1.txt" || fail "登入 $1 沒有這一行：$2；實際的輸出：$(cat "$out/login-$1.txt")"
}

if [[ $case == default ]]; then
  for name in console ssh change; do
    grep -qF "$marker" "$out/login-$name.txt" || fail "登入 $name 沒有提醒"
  done
  expect rdp 'reminder: 請更改密碼'
  expect changed 'reminder: none'
  exit
fi

# 勾選安裝器：三項中第二項失敗、空的版本檔改用最新的發佈版本、沒有 sudo 權限
if [[ $case == installer ]]; then
  log=/home/bigred/.cache/provision-installer/last.log
  expect installer 'run title: Provision 安裝器 - provision 9.9.1（指定）'
  expect installer 'cancel title: Provision 安裝器 - provision 9.9.2（自動選）'
  # 清單與發佈的索引相同，只少了示範腳本
  names=$(sed -n 's|^ubuntu/\([^\t]*\)\.sh\t.*|\1|p' /var/lib/provision-release/raw/v9.9.1/linux/ubuntu/index.tsv)
  grep -q '^demo-' <<<"$names" || fail "發佈的索引沒有示範腳本，無法確認已略過"
  names=$(grep -v '^demo-' <<<"$names" | tr '\n' ' ')
  expect installer "run names: ${names% }"
  expect installer "cancel names: ${names% }"
  expect installer 'run result title: Provision 安裝器 - provision 9.9.1（指定）'
  expect installer "run result text: 有 1 項失敗，其他項目已執行完成。 紀錄在 $log"
  expect installer 'run result: aa-first,成功,'
  expect installer 'run result: bb-second,失敗,故意失敗'
  expect installer 'run result: cc-third,略過,第三項已是預期的狀態'
  expect installer 'run status: 1'
  expect installer 'cancel status: 0'
  # 每一項都只執行一次，取消與沒有權限時都不執行
  [[ $(tr '\n' ' ' </var/log/provision-case-installer) == 'aa-first bb-second cc-third ' ]] ||
    fail "執行的項目不符：$(cat /var/log/provision-case-installer)"
  # 紀錄只有本人可讀
  [[ $(stat -c '%a %U' "$log") == '600 bigred' ]] || fail "$log 的權限不符"
  grep -q '^refused output: 錯誤：目前的使用者不能免密碼使用 sudo' "$out/login-refused.txt" ||
    fail "沒有說明缺少 sudo 權限；實際的輸出：$(cat "$out/login-refused.txt")"
  expect refused 'refused status: 1'
  exit
fi

! grep -qF "$marker" "$out/login-console.txt" || fail "bigred 不應提醒"
for name in "${hidden[@]}"; do
  # 套件的捷徑存在，沒有出現才是因為被隱藏
  [[ -e /usr/share/applications/$name.desktop ]] || fail "前置沒有提供捷徑 $name"
  expect rdp "shortcut: $name hidden"
done
expect rdp 'sudo: 0'
grep -Eq '^groups: (.* )?sudo( |$)' "$out/login-rdp.txt" || fail "alice 的工作階段沒有 sudo 群組"
grep -q '^font: .*"Noto Sans CJK TC"' "$out/login-rdp.txt" || fail "預設字型不是 Noto Sans CJK TC"
expect rdp 'locale: zh_TW.UTF-8 zh_TW.UTF-8 UTF-8'
expect rdp 'installer: Provision 安裝器 - provision 0.1.1（指定）'
expect rdp 'input: 你好'
