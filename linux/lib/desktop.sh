# shellcheck shell=bash
# 兩種桌面共用的步驟。在 lib/common.sh、lib/system.sh、lib/account.sh 與 lib/user-settings.sh 之後載入，不單獨執行。
#
# lxqt.sh 與 xfce.sh 依下列順序呼叫，MUST NOT 放在條件式或 || 的左邊（set -e 會失效）：
#   1. provision_require_root、provision_no_args "$@"、provision_desktop_check、provision_user_settings_check，
#      以及重設時的 provision_user_settings_check_running（輸入法的程序是 fcitx5）。到這裡為止不改動系統
#   2. trap provision_desktop_reminder EXIT，並讓 HUP、INT、TERM 以 exit 結束，中途失敗時才也會提醒
#   3. provision_desktop_baseline provision_run ubuntu/baseline.sh
#   4. provision_desktop_packages <lxqt|xfce>；xfce.sh 接著自己加入 Mozilla 來源並安裝 Firefox
#   5. provision_desktop_system、provision_desktop_user
#   6. provision_desktop_input_settings 與各桌面自己的 provision_user_settings
#   7. provision_desktop_start <工作階段命令>
# 4 到 7 的每個函式都設定 PROVISION_CHANGED，下一次呼叫會覆寫，腳本要自己累計。

# 這次安裝可能產生的 TLS 私鑰、憑證與 RSA 金鑰
_provision_desktop_key_files=(
  /etc/ssl/private/ssl-cert-snakeoil.key
  /etc/ssl/certs/ssl-cert-snakeoil.pem
  /etc/xrdp/rsakeys.ini
)

_provision_desktop_changed=0

# 寫入檔案並累計是否有改動；參數同 provision_write_file
_provision_desktop_write() {
  provision_write_file "$@"
  ((PROVISION_CHANGED == 0)) || _provision_desktop_changed=1
}

# 已存在的帳號不得是系統帳號
_provision_desktop_check_uid() {
  local uid
  uid=$(getent passwd "$provision_rdp_user" | cut -d: -f3) || uid=
  [[ -z $uid ]] || ((uid >= 1000 && uid <= 59999)) ||
    provision_die "PROVISION_RDP_USER 是既有的系統帳號：$provision_rdp_user（UID $uid）"
}

# 檢查並取出全部帶入值，不改動系統。密碼從環境移除，之後執行的命令就收不到。
# 設定下列不匯出的變數：provision_rdp_user（生效的名稱）、provision_rdp_password、provision_rdp_password_given，
# 以及 provision_take_password 的 provision_password、provision_password_given（bigred 的密碼）
provision_desktop_check() {
  local name
  # 先移除，才不會沿用呼叫端環境內同名變數的匯出屬性
  unset provision_rdp_user provision_rdp_password provision_rdp_password_given \
    provision_password provision_password_given
  provision_rdp_user=${PROVISION_RDP_USER:-bigred}
  provision_rdp_password=
  provision_rdp_password_given=false
  if [[ -v PROVISION_RDP_PASSWORD ]]; then
    provision_rdp_password=$PROVISION_RDP_PASSWORD
    provision_rdp_password_given=true
    unset PROVISION_RDP_PASSWORD
  fi
  provision_take_password

  # 逐字列出，結果才不受語系的排序影響
  [[ $provision_rdp_user =~ ^[abcdefghijklmnopqrstuvwxyz_][abcdefghijklmnopqrstuvwxyz0123456789_-]{0,31}$ ]] ||
    provision_die "PROVISION_RDP_USER 必須以小寫英文字母或底線開頭，只含小寫英文字母、數字、底線與連字號，最多 32 個字元"
  [[ $provision_rdp_user != root ]] || provision_die "PROVISION_RDP_USER 不得為 root"
  _provision_desktop_check_uid

  if $provision_rdp_password_given; then
    [[ -n $provision_rdp_password && $provision_rdp_password != *$'\n'* ]] ||
      provision_die "PROVISION_RDP_PASSWORD 不得為空或含換行"
    # 同一個帳號只有一個密碼，由一鍵基準設定
    if [[ $provision_rdp_user == bigred ]]; then
      if $provision_password_given && [[ $provision_password != "$provision_rdp_password" ]]; then
        provision_die "遠端桌面使用者是 bigred 時，PROVISION_RDP_PASSWORD 與 PROVISION_BIGRED_PASSWORD 不得不同"
      fi
      provision_password=$provision_rdp_password
      provision_password_given=true
    fi
  fi

  # 一鍵基準的其他帶入值，與 baseline.sh 檢查的相同
  for name in PROVISION_TIMEZONE PROVISION_NTP_SERVER PROVISION_APT_MIRROR PROVISION_WAIT_TIMEOUT; do
    provision_value "$name" >/dev/null
  done
  provision_refuse_in_cloud_init
}

# 比對 provision_rdp_user 密碼的程式；只用於不是 bigred 的使用者。
# user= 這一行也由登入提醒與圖形提醒讀取，以判斷登入的人是不是這個使用者
_provision_desktop_password_program() {
  cat <<'EOF'
#!/usr/bin/env bash
# 比對遠端桌面使用者目前的密碼。沒有參數時與公開預設值比對；--stdin 改為與標準輸入的一行比對。
# 結束碼：0 相同、10 不同、其他為無法判斷。MUST NOT 印出密碼或雜湊。
set -euo pipefail
PATH=/usr/sbin:/usr/bin:/sbin:/bin
EOF
  printf 'user=%s\n' "$provision_rdp_user"
  cat <<'EOF'

password=bigred
if [[ ${1:-} == --stdin ]]; then
  IFS= read -r password
fi

entry=$(getent shadow "$user")
hash=${entry#*:}
hash=${hash%%:*}
case $hash in
'') exit 1 ;;
'!'* | '*'*) exit 10 ;; # 不能以密碼登入
esac

# shellcheck disable=SC2016 # 內容是 Perl
actual=$(printf '%s\n%s\n' "$password" "$hash" |
  perl -e 'chomp(my ($p, $h) = <STDIN>); my $c = crypt($p, $h); print defined $c ? $c : ""')
[[ -n $actual && $actual != '*'* ]] || exit 1
[[ $actual == "$hash" ]] || exit 10
EOF
}

_provision_desktop_password_compare() {
  bash -c "$(_provision_desktop_password_program)" provision-rdp-password-check "$@"
}

# 目前的密碼是否等於標準輸入的一行；無法判斷時視為不同
_provision_desktop_password_matches() {
  _provision_desktop_password_compare --stdin 2>/dev/null
}

# 需要時印出結尾的提醒；由腳本以 trap EXIT 呼叫。兩個帳號各自判斷
provision_desktop_reminder() {
  local status=0
  provision_password_reminder
  [[ ${provision_rdp_user:-bigred} != bigred ]] || return 0
  getent passwd "$provision_rdp_user" >/dev/null || return 0
  _provision_desktop_password_compare </dev/null 2>/dev/null || status=$?
  # 無法判斷時也提醒
  if ((status != 10)); then
    printf '提醒：%s 仍使用公開的預設密碼，任何連得到這台主機的人都能登入；請執行 passwd %s 更改\n' \
      "$provision_rdp_user" "$provision_rdp_user"
  fi
}

# provision_desktop_baseline provision_run ubuntu/baseline.sh：執行一鍵基準，再等待網路恢復；只有 bigred 的密碼會傳給它。
# 命令由腳本傳入：離線檢查與指紋只看腳本自己的 provision_run，寫在這裡會漏掉串接關係
provision_desktop_baseline() {
  local mirror timeout deadline waiting=false
  if $provision_password_given; then
    PROVISION_BIGRED_PASSWORD=$provision_password "$@" || exit
  else
    "$@" || exit
  fi
  provision_password=

  mirror=$(provision_value PROVISION_APT_MIRROR) || exit 1
  timeout=$(provision_value PROVISION_WAIT_TIMEOUT) || exit 1
  deadline=$((SECONDS + timeout))
  # 只確認連得到，所以不加 -f：有些鏡像站不允許列出目錄，但套件仍可下載
  until curl -gsS -o /dev/null --connect-timeout 5 --max-time 10 "$mirror" 2>/dev/null; do
    if ! $waiting; then
      echo "說明：等待網路恢復，最多 $timeout 秒"
      waiting=true
    fi
    ((SECONDS + 5 < deadline)) || provision_die "等待網路恢復超過 $timeout 秒，無法連到 PROVISION_APT_MIRROR 的網址"
    sleep 5
  done
}

# 印出套件，每行一個；參數是桌面與 Ubuntu 版本。
# Firefox 不在內：它要先加入 Mozilla 來源，而且 Ubuntu 的同名套件已安裝時也要換掉，由 xfce.sh 處理
_provision_desktop_package_list() {
  local -a packages=(
    xrdp xorgxrdp xserver-xorg-core dbus-x11 dbus-user-session fonts-noto-cjk language-pack-zh-hant zenity
    fcitx5 fcitx5-chewing fcitx5-config-qt fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 fcitx5-frontend-qt5
  )
  # 22.04 沒有這個套件
  [[ $2 == 22.04 ]] || packages+=(fcitx5-frontend-qt6)
  case $1 in
  lxqt) packages+=(lxqt-core lxqt-policykit lxqt-theme-debian openbox qterminal) ;;
  xfce) packages+=(xfce4 xfce4-terminal mousepad) ;;
  *) provision_die "不認得的桌面：$1" ;;
  esac
  printf '%s\n' "${packages[@]}"
}

# 印出已存在的金鑰檔
_provision_desktop_keys() {
  local file
  for file in "${_provision_desktop_key_files[@]}"; do
    [[ ! -e $file ]] || printf '%s\n' "$file"
  done
}

# 刪除不在清單（第一個參數）內的金鑰檔，以及指向憑證的雜湊連結
_provision_desktop_remove_new_keys() {
  local file
  for file in "${_provision_desktop_key_files[@]}"; do
    [[ $'\n'$1$'\n' != *$'\n'"$file"$'\n'* ]] || continue
    rm -f "$file"
    if [[ $file == *.pem && -d ${file%/*} ]]; then
      find "${file%/*}" -maxdepth 1 -type l -lname "${file##*/}" -delete
    fi
  done
}

# provision_desktop_packages <lxqt|xfce>：安裝桌面、遠端桌面與輸入法的套件（不含 Firefox）
provision_desktop_packages() {
  local version list package changed=0
  local -a packages
  version=$(. /etc/os-release && printf '%s' "$VERSION_ID") || exit 1
  list=$(_provision_desktop_package_list "$1" "$version") || exit 1
  mapfile -t packages <<<"$list"
  for package in "${packages[@]}"; do
    _provision_is_installed "$package" || changed=1
  done
  if [[ $(provision_environment) == none ]]; then
    # 安裝 ssl-cert 與 xrdp 時會產生金鑰；不論成功、失敗或中斷，映像都不能留下
    (
      existing=$(_provision_desktop_keys)
      trap '_provision_desktop_remove_new_keys "$existing"' EXIT
      trap 'exit 129' HUP
      trap 'exit 130' INT
      trap 'exit 143' TERM
      provision_install "${packages[@]}"
    ) || exit
  else
    provision_install "${packages[@]}" || exit
  fi
  PROVISION_CHANGED=$changed
}

# 寫入整台機器的設定、圖形提醒與產生金鑰的程式
provision_desktop_system() {
  _provision_desktop_changed=0
  # provision-locale.sh 在非 SSH 登入時設為英文，Xsession.d 在它之後載入
  _provision_desktop_write /etc/X11/Xsession.d/21provision-desktop 0644 <<'EOF'
# 由 provision 的桌面腳本產生：遠端桌面使用中文與 fcitx5；由 /etc/X11/Xsession 載入
if [ -n "${XRDP_SESSION:-}" ]; then
  LANG=zh_TW.UTF-8
  LC_ALL=$LANG
  GTK_IM_MODULE=fcitx
  QT_IM_MODULE=fcitx
  XMODIFIERS=@im=fcitx
  export LANG LC_ALL GTK_IM_MODULE QT_IM_MODULE XMODIFIERS
  unset LANGUAGE
fi
EOF
  _provision_desktop_write /etc/xdg/autostart/provision-fcitx5.desktop 0644 <<'EOF'
[Desktop Entry]
Type=Application
Name=Provision Fcitx 5
Name[zh_TW]=Provision 輸入法
Exec=fcitx5
NoDisplay=true
EOF
  _provision_desktop_write /etc/xdg/autostart/provision-password.desktop 0644 <<'EOF'
[Desktop Entry]
Type=Application
Name=Provision password reminder
Name[zh_TW]=Provision 密碼提醒
Exec=/usr/local/bin/provision-password-dialog
NoDisplay=true
EOF
  _provision_desktop_write /usr/local/bin/provision-password-dialog 0755 <<'EOF'
#!/usr/bin/env bash
# 由 provision 的桌面腳本產生：仍使用公開預設密碼時，每次登入圖形桌面都提醒
set -euo pipefail

user=$(id -un)
check=/usr/local/sbin/provision-rdp-password-check
if [[ $user == bigred ]]; then
  check=/usr/local/sbin/provision-password-check
elif ! grep -qxF "user=$user" "$check" 2>/dev/null; then
  exit 0
fi

status=0
sudo -n "$check" </dev/null >/dev/null 2>&1 || status=$?
# 10 表示已經改掉；無法判斷時也提醒
((status != 10)) || exit 0
exec zenity --warning --width=420 --title='請更改密碼' \
  --text='仍使用公開的預設密碼，任何連得到這台主機的人都能登入。請開啟終端機，執行 passwd 更改。'
EOF
  _provision_desktop_write /usr/local/sbin/provision-desktop-keys 0755 <<'EOF'
#!/usr/bin/env bash
# 產生缺少的遠端桌面 TLS 與 RSA 金鑰；映像在容器第一次啟動、xrdp 啟動之前執行。
# 不需網路也沒有參數，不覆寫既有金鑰；以 root 執行，任一項失敗時以 1 結束。
set -euo pipefail
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

[[ $# == 0 ]] || fail "不接受參數"
[[ $(id -u) == 0 ]] || fail "需要以 root 執行"

key=/etc/ssl/private/ssl-cert-snakeoil.key
certificate=/etc/ssl/certs/ssl-cert-snakeoil.pem
rsa=/etc/xrdp/rsakeys.ini

if [[ ! -s $key ]]; then
  # 沒有私鑰的憑證不能使用，所以一起重新產生
  make-ssl-cert generate-default-snakeoil --force-overwrite || fail "無法產生 TLS 金鑰"
  [[ -s $key && -s $certificate ]] || fail "沒有產生 TLS 金鑰"
elif [[ ! -s $certificate ]]; then
  fail "只有私鑰 $key，沒有憑證 $certificate；為了不覆寫它而停止"
fi

if [[ ! -s $rsa ]]; then
  # 完成後才改名，中斷時不會留下不完整的金鑰
  directory=$(mktemp -d "${rsa%/*}/.provision.XXXXXX")
  trap 'rm -rf "$directory"' EXIT
  trap 'exit 1' HUP INT TERM
  (umask 077 && xrdp-keygen xrdp "$directory/rsakeys.ini" >/dev/null) || fail "無法產生 RSA 金鑰"
  [[ -s $directory/rsakeys.ini ]] || fail "沒有產生 RSA 金鑰"
  # Ubuntu 的 xrdp 以 xrdp 使用者執行
  chown xrdp:xrdp "$directory/rsakeys.ini"
  chmod 0600 "$directory/rsakeys.ini"
  mv -f "$directory/rsakeys.ini" "$rsa"
fi
EOF
  PROVISION_CHANGED=$_provision_desktop_changed
}

# 安裝登入時的提醒；只用於不是 bigred 的使用者
_provision_desktop_install_reminder() {
  _provision_desktop_write /usr/local/sbin/provision-rdp-password-check 0755 < <(_provision_desktop_password_program)
  # "" 表示不接受參數，使用者才不能用 --stdin 猜測密碼
  provision_sudoers 90-provision-rdp-password-check \
    <<<"$provision_rdp_user ALL=(root) NOPASSWD: /usr/local/sbin/provision-rdp-password-check \"\""
  ((PROVISION_CHANGED == 0)) || _provision_desktop_changed=1
  # 本機 console 沒有中文字型，所以同時寫英文
  _provision_desktop_write /etc/profile.d/provision-rdp-password.sh 0644 <<'EOF'
# 由 provision 的桌面腳本產生：仍使用公開預設密碼時，每次互動登入都提醒
case $- in
*i*)
  if grep -qxF "user=$(id -un)" /usr/local/sbin/provision-rdp-password-check 2>/dev/null; then
    provision_status=0
    sudo -n /usr/local/sbin/provision-rdp-password-check >/dev/null 2>&1 || provision_status=$?
    # 10 表示已經改掉；無法判斷時也提醒
    if [ "$provision_status" -ne 10 ]; then
      echo 'WARNING: default password. Run "passwd" to change it now.'
      echo '提醒：仍使用公開的預設密碼，請執行 passwd 更改。'
    fi
    unset provision_status
  fi
  ;;
esac
EOF
}

# 建立可使用 sudo 的遠端桌面使用者，並安裝登入時的提醒；bigred 已由一鍵基準完成，只讀回狀態
provision_desktop_user() {
  local user=$provision_rdp_user created=false
  local -a options=()
  _provision_desktop_changed=0
  if [[ $user != bigred ]]; then
    # 安裝套件時可能剛好建立同名的系統帳號，所以再檢查一次
    _provision_desktop_check_uid
    if ! getent passwd "$user" >/dev/null; then
      ! getent group "$user" >/dev/null || options=(-g "$user")
      useradd -m -s /bin/bash "${options[@]}" "$user" || provision_die "無法建立使用者 $user"
      created=true
      _provision_desktop_changed=1
      $provision_rdp_password_given || provision_rdp_password=$PROVISION_DEFAULT_PASSWORD
    fi
    # 沒有帶入時不更動既有的密碼；與目前相同時不重設，雜湊才不會改變
    if $created || $provision_rdp_password_given; then
      if ! _provision_desktop_password_matches <<<"$provision_rdp_password"; then
        if ! chpasswd <<<"$user:$provision_rdp_password" >/dev/null ||
          ! _provision_desktop_password_matches <<<"$provision_rdp_password"; then
          # 留下沒有密碼的帳號時，重跑會當成既有帳號而不設定密碼
          ! $created || userdel --remove "$user"
          provision_die "無法設定 $user 的密碼"
        fi
        _provision_desktop_changed=1
      fi
    fi
    if [[ " $(id -nG "$user") " != *" sudo "* ]]; then
      usermod -aG sudo "$user" || provision_die "無法把 $user 加入 sudo 群組"
      _provision_desktop_changed=1
    fi
    _provision_desktop_install_reminder
  fi
  provision_rdp_password=
  getent passwd "$user" >/dev/null || provision_die "沒有使用者 $user"
  [[ " $(id -nG "$user") " == *" sudo "* ]] || provision_die "$user 不屬於 sudo 群組"
  PROVISION_CHANGED=$_provision_desktop_changed
}

# provision_user_settings 的寫入函式，參數是 <使用者> <家目錄>；切換鍵是 fcitx5 預設的 Ctrl+Space
_provision_desktop_input_write() {
  provision_user_write "$1" "$2/.config/fcitx5/profile" <<'EOF'
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=chewing

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=chewing
Layout=

[GroupOrder]
0=Default
EOF
}

# 放入輸入法的使用者設定；已有設定與重設的處理、PROVISION_CHANGED 都由 provision_user_settings 負責
provision_desktop_input_settings() {
  provision_user_settings 輸入法 _provision_desktop_input_write '' .config/fcitx5
}

# 選擇遠端登入的桌面；第一個參數是 /usr/bin 內的工作階段命令
_provision_desktop_select() {
  local session=/usr/bin/$1 state other=lxqt-session label=LXQt
  [[ -x $session ]] || provision_die "找不到工作階段程式 $session"
  state=$(update-alternatives --query x-session-manager 2>/dev/null) || state=
  # 自動選擇會隨之後安裝的套件改變，所以一律明確指定
  if ! grep -qxF 'Status: manual' <<<"$state" || ! grep -qxF "Value: $session" <<<"$state"; then
    update-alternatives --set x-session-manager "$session" || provision_die "無法選擇桌面 $session"
    _provision_desktop_changed=1
    if [[ $1 == *lxqt* ]]; then
      other=xfce4-session label=XFCE
    fi
    if _provision_is_installed "$other"; then
      echo "說明：主機已有 $label，遠端登入改用這次安裝的桌面"
    fi
  fi
  state=$(update-alternatives --query x-session-manager) || provision_die "無法讀取選擇的桌面"
  grep -qxF "Value: $session" <<<"$state" || provision_die "遠端登入的桌面不是 $session"
}

# 印出金鑰檔的雜湊；前後比對就知道有沒有改動
_provision_desktop_keys_state() {
  local file
  for file in "${_provision_desktop_key_files[@]}"; do
    [[ ! -f $file ]] || sha256sum "$file"
  done
}

# 22.04 與 24.04 的 xrdp 以 xrdp 使用者執行，不在 ssl-cert 群組就讀不到 TLS 私鑰，連線會退回較弱的 RDP 加密
_provision_desktop_allow_tls() {
  [[ " $(id -nG xrdp) " != *" ssl-cert "* ]] || return 0
  usermod -aG ssl-cert xrdp || provision_die "無法把 xrdp 加入 ssl-cert 群組"
  [[ " $(id -nG xrdp) " == *" ssl-cert "* ]] || provision_die "xrdp 不屬於 ssl-cert 群組"
  _provision_desktop_changed=1
}

# _provision_desktop_lacks_group <程序的 status 檔> <GID>：不是 root，且還沒有這個群組。
# 看程序而不看帳號，所以加入群組後、重新啟動前中斷時，重跑仍會重新啟動
_provision_desktop_lacks_group() {
  awk -v gid="$2" '
    $1 == "Uid:" { root = $3 == 0 }
    $1 == "Groups:" { for (i = 2; i <= NF; i++) if ($i == gid) found = 1 }
    END { exit !(NR > 0 && !root && !found) }
  ' "$1"
}

# 讓執行中的 xrdp 取得新的群組
_provision_desktop_refresh_xrdp() {
  local pid gid
  systemctl is-active --quiet xrdp || return 0
  pid=$(systemctl show -p MainPID --value xrdp)
  gid=$(getent group ssl-cert | cut -d: -f3)
  if _provision_desktop_lacks_group "/proc/$pid/status" "$gid"; then
    systemctl restart xrdp || provision_die "無法重新啟動 xrdp"
    _provision_desktop_changed=1
  fi
}

# provision_desktop_start <工作階段命令>：選擇桌面、產生缺少的金鑰、啟動服務並讀回。命令例如 startlxqt、startxfce4
provision_desktop_start() {
  local keys name
  _provision_desktop_changed=0
  _provision_desktop_select "$1"
  _provision_desktop_allow_tls
  if [[ $(provision_environment) == none ]]; then
    provision_skip "沒有服務管理程式，不產生遠端桌面的金鑰；容器第一次啟動時請執行 /usr/local/sbin/provision-desktop-keys"
  else
    keys=$(_provision_desktop_keys_state)
    /usr/local/sbin/provision-desktop-keys || provision_die "產生遠端桌面的金鑰失敗"
    [[ $(_provision_desktop_keys_state) == "$keys" ]] || _provision_desktop_changed=1
    _provision_desktop_refresh_xrdp
    for name in xrdp xrdp-sesman; do
      if ! systemctl is-enabled --quiet "$name" || ! systemctl is-active --quiet "$name"; then
        _provision_desktop_changed=1
      fi
    done
  fi
  # xrdp 會一併啟動 xrdp-sesman。順序不能相反：兩者都停止時先啟動 xrdp-sesman，xrdp 會一直停在啟動中（實測）
  provision_service xrdp
  provision_service xrdp-sesman
  # shellcheck disable=SC2034 # 由載入的腳本使用
  PROVISION_CHANGED=$_provision_desktop_changed
}
