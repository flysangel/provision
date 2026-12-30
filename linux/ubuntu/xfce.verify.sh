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

# 內容的指紋；檔案不存在時失敗
digest() {
  cat "$@" | sha256sum | cut -d' ' -f1
}

is_installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

environment=$PROVISION_TEST_ENVIRONMENT
stage=$PROVISION_TEST_STAGE
case=$PROVISION_TEST_CASE
out=$PROVISION_TEST_OUTPUT
runs=("$out"/run-*.txt)
saved=/var/lib/provision-case
keys=(/etc/ssl/private/ssl-cert-snakeoil.key /etc/ssl/certs/ssl-cert-snakeoil.pem /etc/xrdp/rsakeys.ini)

if [[ $stage == image ]]; then
  for file in "${keys[@]}"; do
    [[ -s $file ]] || fail "沒有產生 $file"
    echo "differs: ${file##*/}=$(digest "$file")"
  done
  exit
fi

if [[ $case == root-user || $case == system-user ]]; then
  text='PROVISION_RDP_USER 不得為 root'
  [[ $case == root-user ]] || text='PROVISION_RDP_USER 是既有的系統帳號：daemon'
  for file in "${runs[@]}"; do
    grep -qF "錯誤：$text" "$file" || fail "$file 沒有說明原因：$text"
  done
  ! getent passwd bigred >/dev/null || fail "已建立 bigred"
  ! is_installed xrdp || fail "已安裝 xrdp"
  for file in /etc/profile.d/provision-* /etc/sudoers.d/*provision* /etc/apt/*/provision-*; do
    [[ ! -e $file ]] || fail "檢查帶入值之前就寫入了 $file"
  done
  echo "state: users=$(digest /etc/passwd /etc/shadow)"
  exit
fi

# 每個案例的預期
user=bigred
reminder=false
password=
case $case in
image | given-default | other-desktop) reminder=true password=bigred ;;
default)
  reminder=true password=bigred
  # 由登入步驟改掉
  [[ $stage != login ]] || password=$PROVISION_CASE_PASSWORD
  ;;
existing) password=old-public-test-value ;;
reset) password=$PROVISION_RDP_PASSWORD ;;
custom) user=alice password=$PROVISION_RDP_PASSWORD ;;
*) fail "不認得的案例：$case" ;;
esac

# 執行的輸出
for file in "${runs[@]}"; do
  if $reminder; then
    [[ $(tail -n 1 "$file") == '提醒：bigred 仍使用公開的預設密碼'* ]] || fail "$file 的最後一行不是提醒"
  else
    ! grep -q '^提醒：' "$file" || fail "$file 不應提醒"
  fi
  for name in PROVISION_RDP_PASSWORD PROVISION_BIGRED_PASSWORD PROVISION_CASE_PASSWORD; do
    # 公開預設值與帳號同名，一定會出現
    [[ -n ${!name:-} && ${!name} != bigred ]] || continue
    ! grep -qF -- "${!name}" "$file" || fail "$file 含有 $name 的值"
  done
done
grep -q '^成功：已設定 XFCE 桌面' "$out/run-1.txt" || fail "第一次執行沒有回報成功"
if [[ -e $out/run-2.txt ]]; then
  if [[ $case == reset ]]; then
    grep -q '^成功：已設定 XFCE 桌面' "$out/run-2.txt" || fail "第二次重設沒有回報成功"
  else
    ! grep -q '^成功：已設定 XFCE 桌面' "$out/run-2.txt" || fail "第二次執行沒有改動，卻回報成功"
    grep -q '^略過：XFCE 桌面已是預期的狀態' "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  fi
fi

# 套件
packages=(
  xrdp xorgxrdp xserver-xorg-core dbus-x11 dbus-user-session fonts-noto-cjk language-pack-zh-hant zenity
  fcitx5 fcitx5-chewing fcitx5-config-qt fcitx5-frontend-gtk3 fcitx5-frontend-gtk4 fcitx5-frontend-qt5
  xfce4 xfce4-terminal mousepad firefox firefox-l10n-zh-tw
)
[[ $PROVISION_TEST_PLATFORM == ubuntu-22.04 ]] || packages+=(fcitx5-frontend-qt6)
for name in "${packages[@]}"; do
  is_installed "$name" || fail "沒有安裝 $name"
done

# Firefox 來自 Mozilla，之後的更新也是
version=$(dpkg-query -W -f '${Version}' firefox)
[[ $version != *snap* ]] || fail "Firefox 是 Ubuntu 的 snap 轉接套件：$version"
policy=$(LC_ALL=C apt-cache policy firefox)
awk '
  $1 == "***" { installed = 1; next }
  $2 ~ /^-?[0-9]+$/ { installed = 0 }
  installed && $2 ~ /^https:\/\/packages\.mozilla\.org\// { found = 1 }
  END { exit !found }
' <<<"$policy" || fail "已安裝的 Firefox 不是來自 packages.mozilla.org：$policy"
candidate=$(awk '$1 == "Candidate:" { print $2 }' <<<"$policy")
[[ -n $candidate && $candidate != *snap* && $candidate != '(none)' ]] || fail "Firefox 的候選版本不符：$candidate"
grep -q '^Exec=.*firefox' /usr/share/applications/firefox.desktop || fail "選單沒有 Firefox"
echo "state: firefox=$version"

# 系統設定
files=(
  /etc/X11/Xsession.d/21provision-desktop /etc/xdg/autostart/provision-fcitx5.desktop
  /etc/xdg/autostart/provision-password.desktop /usr/local/bin/provision-password-dialog
  /usr/local/sbin/provision-desktop-keys /etc/apt/preferences.d/provision-mozilla
  /etc/apt/sources.list.d/provision-mozilla.list /etc/apt/keyrings/provision-mozilla.asc
)
reminder_files=(
  /usr/local/sbin/provision-rdp-password-check /etc/sudoers.d/90-provision-rdp-password-check
  /etc/profile.d/provision-rdp-password.sh
)
if [[ $user == bigred ]]; then
  for file in "${reminder_files[@]}"; do
    [[ ! -e $file ]] || fail "使用者是 bigred 時不應有 $file"
  done
else
  files+=("${reminder_files[@]}")
fi
echo "state: files=$(digest "${files[@]}")"
alternative=$(update-alternatives --query x-session-manager)
grep -qx 'Status: manual' <<<"$alternative" || fail "桌面不是明確指定"
grep -qx 'Value: /usr/bin/startxfce4' <<<"$alternative" || fail "遠端登入的桌面不是 XFCE"
[[ $(readlink /etc/alternatives/x-session-manager) == /usr/bin/startxfce4 ]] || fail "x-session-manager 不是 startxfce4"

# password_is <使用者> <密碼>：以標準輸入交給 perl，密碼不進程序的命令列
password_is() {
  local hash
  hash=$(getent shadow "$1" | cut -d: -f2)
  printf '%s\n%s\n' "$2" "$hash" |
    perl -e 'chomp(my ($p, $h) = <STDIN>); my $c = crypt($p, $h); exit(defined $c && $c eq $h ? 0 : 1)'
}

# 使用者
cd /
for name in bigred "$user"; do
  [[ " $(id -nG "$name") " == *" sudo "* ]] || fail "$name 不屬於 sudo 群組"
  su "$name" -c 'sudo -k; sudo -n id -u' 2>/dev/null | grep -qx 0 || fail "$name 不能使用 sudo"
done
password_is "$user" "$password" || fail "$user 的密碼不是預期的值"
if [[ $case == custom ]]; then
  password_is bigred "$PROVISION_BIGRED_PASSWORD" || fail "bigred 的密碼不是帶入的值"
fi
if [[ $case == existing ]]; then
  [[ $(getent shadow bigred | cut -d: -f2) == "$(<"$saved/hash")" ]] || fail "沒有帶入密碼，bigred 的密碼卻改變了"
fi
# default 的密碼在登入步驟改變
[[ $case == default ]] || echo "state: password=$(getent shadow bigred "$user" | cut -d: -f1,2 | sha256sum)"

# 確認使用者得到完整的預設設定，並印出它們的指紋
check_settings() {
  local name=$1 config=/home/$1/.config file
  local -a settings=(
    "$config/xfce4/helpers.rc" "$config/xfce4/terminal/terminalrc"
    "$config/xfce4/xfconf/xfce-perchannel-xml/xfce4-terminal.xml"
    "$config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml" "$config/fcitx5/profile"
  )
  for file in "${settings[@]}"; do
    [[ -f $file ]] || fail "$name 沒有 $file"
    [[ $(stat -c %U "$file") == "$name" ]] || fail "$file 不屬於 $name"
  done
  grep -qx 'WebBrowser=firefox' "${settings[0]}" || fail "$name 的瀏覽器不是 Firefox"
  grep -qx 'TerminalEmulator=xfce4-terminal' "${settings[0]}" || fail "$name 的終端機不是 xfce4-terminal"
  grep -qx 'FontName=Noto Sans Mono CJK TC 12' "${settings[1]}" || fail "$name 的 terminalrc 沒有字型"
  grep -qx "DefaultWorkingDir=/home/$name" "${settings[1]}" || fail "$name 的 terminalrc 沒有工作目錄"
  grep -qF 'value="Noto Sans Mono CJK TC 12"' "${settings[2]}" || fail "$name 的 xfce4-terminal.xml 沒有字型"
  grep -qF "value=\"/home/$name\"" "${settings[2]}" || fail "$name 的 xfce4-terminal.xml 沒有工作目錄"
  grep -qF 'name="monitorrdp0"' "${settings[3]}" || fail "$name 的 xfce4-desktop.xml 沒有遠端桌面的背景"
  grep -qx 'Name=chewing' "${settings[4]}" || fail "$name 的輸入法沒有注音"
  [[ ! -e $config/provision/xfce-incomplete ]] || fail "$name 的 XFCE 設定沒有放完"
  # 登入後桌面會改寫這些檔案，所以只有不登入的容器案例比對前後
  if [[ $environment == container ]]; then
    echo "state: settings-$name=$(digest "${settings[@]}")"
  fi
}

if [[ $stage != login ]]; then
  for name in bigred "$user"; do
    check_settings "$name"
  done
fi
# 設定內使用的名稱必須是套件認得的
for name in firefox xfce4-terminal; do
  [[ -f /usr/share/xfce4/helpers/$name.desktop ]] || fail "XFCE 沒有預設程式 $name"
done
for name in font-name default-working-dir; do
  grep -qaF "$name" /usr/bin/xfce4-terminal || fail "xfce4-terminal 沒有設定 $name"
done

case $case in
existing)
  diff -r "$saved/dave" /home/dave/.config >/dev/null || fail "dave 的設定被更動"
  for file in "${runs[@]}"; do
    for name in XFCE 輸入法; do
      grep -qxF "略過：dave 已有 $name 的設定，不更動" "$file" || fail "$file 沒有標明略過 dave 的 $name 設定"
    done
  done
  ;;
reset)
  check_settings dave
  [[ ! -e /home/dave/.config/xfce4/custom ]] || fail "重設後仍有 dave 原本的內容"
  for file in "${runs[@]}"; do
    grep -qxF '警告：重設 dave 的 XFCE 設定，將刪除全部內容：/home/dave/.config/xfce4' "$file" ||
      fail "$file 沒有警告重設 dave 的 XFCE 設定"
    grep -qxF '警告：重設 dave 的 輸入法 設定，將刪除全部內容：/home/dave/.config/fcitx5' "$file" ||
      fail "$file 沒有警告重設 dave 的輸入法設定"
  done
  ;;
other-desktop)
  text='說明：主機已有 LXQt，遠端登入改用這次安裝的桌面'
  grep -qxF "$text" "$out/run-1.txt" || fail "沒有說明改用這次安裝的桌面"
  if [[ -e $out/run-2.txt ]]; then
    ! grep -qxF "$text" "$out/run-2.txt" || fail "第二次執行沒有改變桌面，卻說明改用"
  fi
  ;;
esac

if [[ $environment == container ]]; then
  for file in "${runs[@]}"; do
    for text in '不產生遠端桌面的金鑰' '不啟動 xrdp$' '不啟動 xrdp-sesman$'; do
      grep -q "^略過：.*$text" "$file" || fail "$file 沒有標明略過：$text"
    done
  done
  for file in "${keys[@]}"; do
    [[ ! -e $file ]] || fail "映像留下了 $file"
  done
  [[ -z $(find /etc/ssl/certs -lname ssl-cert-snakeoil.pem) ]] || fail "映像留下了憑證的連結"
  exit
fi

# 服務與金鑰
for name in xrdp xrdp-sesman; do
  retry systemctl is-active --quiet "$name" || fail "$name 沒有執行"
  systemctl is-enabled --quiet "$name" || fail "$name 沒有設為開機啟動"
done
echo "state: keys=$(digest "${keys[@]}")"

# 以執行中 xrdp 的身分與群組實際讀取 TLS 私鑰
xrdp_reads_key() {
  local pid uid gid groups
  pid=$(systemctl show -p MainPID --value xrdp)
  [[ -n $pid && $pid != 0 && -r /proc/$pid/status ]] || return 1
  uid=$(awk '$1 == "Uid:" { print $3 }' "/proc/$pid/status") || return 1
  gid=$(awk '$1 == "Gid:" { print $3 }' "/proc/$pid/status") || return 1
  [[ $uid != 0 ]] || return 0
  groups=$(awk '$1 == "Groups:" { for (i = 2; i <= NF; i++) printf "%s%s", (i > 2 ? "," : ""), $i }' "/proc/$pid/status") ||
    return 1
  setpriv --reuid="$uid" --regid="$gid" --groups="${groups:-$gid}" head -c 1 "${keys[0]}" >/dev/null 2>&1
}
retry xrdp_reads_key || fail "執行中的 xrdp 讀不到 TLS 私鑰"

[[ $stage == login ]] || exit 0

# 登入的結果
marker='WARNING: default password'
expect_line() {
  grep -Eq -- "$2" "$1" || fail "$3：$(tail -n 40 "$1")"
}
if [[ $case == custom ]]; then
  file=$out/login-rdp.txt
  expect_line "$file" '^input: 你好$' "沒有輸入「你好」"
  expect_line "$file" '^groups: (.* )?sudo( |$)' "alice 的工作階段不屬於 sudo 群組"
  expect_line "$file" '^LANG=zh_TW\.UTF-8$' "遠端桌面的 LANG 不是中文"
  expect_line "$file" '^LC_ALL=zh_TW\.UTF-8$' "遠端桌面的 LC_ALL 不是中文"
  expect_line "$file" '^font: .*"Noto Sans CJK TC"' "字型不是繁體中文"
  expect_line "$file" '^monitors: .* rdp0 *$' "遠端桌面的螢幕名稱不是 rdp0，桌布不會套用"
  expect_line "$file" '^terminal-font: Noto Sans Mono CJK TC 12$' "沒有讀到終端機的字型"
  expect_line "$file" '^color-style: 0$' "沒有讀到桌布的設定"
  expect_line "$file" '^firefox: .*Firefox' "由選單開啟後沒有 Firefox 的視窗"
  ! grep -qF "$marker" "$out/login-console.txt" || fail "bigred 已使用自己的密碼，不應提醒"
else
  for name in console ssh change; do
    expect_line "$out/login-$name.txt" "$marker" "以 $name 登入沒有提醒"
  done
  expect_line "$out/login-rdp.txt" '^dialog: 請更改密碼$' "圖形桌面沒有提醒"
  expect_line "$out/login-changed.txt" '^dialog: none$' "改掉密碼後圖形桌面仍提醒"
fi
