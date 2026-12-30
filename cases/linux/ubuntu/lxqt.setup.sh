#!/usr/bin/env bash
set -euo pipefail

# 首次開機時其他程序可能正在使用套件清單
install_packages() {
  local count=0
  until apt-get update; do
    count=$((count + 1))
    ((count < 60)) || return 1
    sleep 5
  done
  # 有 TERM 但沒有終端機時，26.04 的套件設定會失敗
  env -u TERM DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 \
    apt-get -o DPkg::Lock::Timeout=300 install -y --no-install-recommends "$@"
}

# write_as <使用者> <路徑>：內容取自標準輸入
write_as() {
  # shellcheck disable=SC2016 # 由使用者身分的 shell 展開
  runuser -u "$1" -- sh -c 'mkdir -p "$(dirname "$1")" && cat >"$1"' sh "$2"
}

# 在本機布置兩個假的發佈版本並提供下載；三支假腳本排在清單最前面，第二支會失敗
fake_release() {
  local root=/var/lib/provision-release version tree name
  for version in 9.9.1 9.9.2; do
    tree=$root/raw/v$version/linux
    mkdir -p "$tree" "$root/releases/download/v$version" "$root/releases/tag"
    cp -r "$PROVISION_TEST_SET"/{run.sh,lib,ubuntu} "$tree/"
    for name in aa-first bb-second cc-third; do
      # shellcheck disable=SC2016 # 內容是假腳本
      printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' '. "$(dirname "$0")/../lib/common.sh"' \
        "echo $name >>/var/log/provision-case-installer" >"$tree/ubuntu/$name.sh"
    done
    echo 'provision_ok "第一項完成"' >>"$tree/ubuntu/aa-first.sh"
    echo 'provision_die "故意失敗"' >>"$tree/ubuntu/bb-second.sh"
    echo 'provision_skip "第三項已是預期的狀態"' >>"$tree/ubuntu/cc-third.sh"
    {
      head -n 1 "$PROVISION_TEST_SET/ubuntu/index.tsv"
      for name in aa-first bb-second cc-third; do
        printf 'ubuntu/%s.sh\t假的項目 %s\tcontainer\tno\n' "$name" "$name"
      done
      tail -n +2 "$PROVISION_TEST_SET/ubuntu/index.tsv"
    } >"$tree/ubuntu/index.tsv"
    (cd "${tree%/*}" && find linux -type f -exec sha256sum {} +) >"$root/releases/download/v$version/SHA256SUMS"
    cp "$tree/run.sh" "$root/releases/download/v$version/run.sh"
    : >"$root/releases/tag/v$version"
  done

  cat >/usr/local/sbin/provision-case-release <<'EOF'
import functools
import http.server


class Handler(http.server.SimpleHTTPRequestHandler):
    def send_head(self):
        if self.path != "/releases/latest":
            return super().send_head()
        self.send_response(302)
        self.send_header("Location", "/releases/tag/v9.9.2")
        self.end_headers()


handler = functools.partial(Handler, directory="/var/lib/provision-release")
http.server.ThreadingHTTPServer(("127.0.0.1", 8099), handler).serve_forever()
EOF
  systemd-run --unit=provision-case-release python3 /usr/local/sbin/provision-case-release

  # 在桌面操作安裝器；由登入的 commands 執行，印出的內容由驗證腳本比對
  install -m 0755 /dev/stdin /usr/local/bin/provision-case-installer <<'EOF'
#!/usr/bin/env bash
# provision-case-installer <run|cancel|refused>：開啟安裝器，操作後印出標題、清單、結果與結束碼
set -euo pipefail
mode=$1
export PROVISION_RELEASE_URL=http://127.0.0.1:8099/releases PROVISION_RAW_URL=http://127.0.0.1:8099/raw

# 等到有這個參數的 zenity 視窗出現；設定 pid 與 window
wait_window() {
  local _
  for _ in {1..90}; do
    pid=$(pgrep -u "$(id -u)" -f -o -- "^zenity $1") || pid=
    if [[ -n $pid ]]; then
      window=$(xdotool search --onlyvisible --pid "$pid" 2>/dev/null | tail -n 1) || window=
      [[ -z $window ]] || return 0
    fi
    sleep 1
  done
  echo "$mode: 沒有出現視窗 $1"
  exit 1
}

press() {
  local key
  xdotool windowactivate --sync "$window"
  sleep 1
  for key; do
    xdotool key "$key"
    sleep 0.3
  done
}

# zenity 3 與 4 的焦點順序不同；勾選前三項後按確定
select_three() {
  if [[ $(zenity --version) == 3.* ]]; then
    press Home Right space Down space Down space Tab Tab Return
  else
    press Tab space Tab space Tab space alt+o
  fi
}

output=$(mktemp)
provision-installer >"$output" 2>&1 &
installer=$!
if [[ $mode == refused ]]; then
  wait_window --error
  press Return
else
  wait_window '--list --checklist'
  echo "$mode title: $(xdotool getwindowname "$window")"
  mapfile -d '' -t arguments <"/proc/$pid/cmdline"
  names=
  for index in "${!arguments[@]}"; do
    [[ ${arguments[index]} != FALSE ]] || names+=" ${arguments[index + 1]}"
  done
  echo "$mode names:$names"
  if [[ $mode == run ]]; then
    select_three
    wait_window '--list --width=900 --height=480'
    echo "$mode result title: $(xdotool getwindowname "$window")"
    mapfile -d '' -t arguments <"/proc/$pid/cmdline"
    for index in "${!arguments[@]}"; do
      [[ ${arguments[index]} != --text=* ]] || echo "$mode result text: ${arguments[index]#--text=}"
      if [[ ${arguments[index]} == --column=原因 ]]; then
        printf "$mode result: %s,%s,%s\n" "${arguments[@]:index+1}"
      fi
    done
  fi
  press Escape
fi
status=0
wait "$installer" || status=$?
sed "s/^/$mode output: /" "$output"
echo "$mode status: $status"
rm -f "$output"
EOF
}

case $PROVISION_TEST_CASE in
existing | reset)
  useradd -m -s /bin/bash -u 1001 bigred
  useradd -m -s /bin/bash -u 1002 dave
  chpasswd <<<"bigred:old-public-test-value"

  write_as dave /home/dave/.config/lxqt/session.conf <<<$'[General]\nwindow_manager=custom'
  write_as dave /home/dave/.config/lxqt/custom.conf <<<'custom'
  write_as dave /home/dave/.config/pcmanfm-qt/lxqt/settings.conf <<<$'[System]\nTerminal=custom'
  write_as dave /home/dave/.config/fcitx5/profile <<<'custom'
  write_as dave /home/dave/.config/fcitx5/custom.conf <<<'custom'
  if [[ $PROVISION_TEST_CASE == existing ]]; then
    # 沒有 LXQt 的設定，但已有檔案管理員的設定
    write_as bigred /home/bigred/.config/pcmanfm-qt/lxqt/settings.conf <<<$'[System]\nTerminal=custom'
  fi

  mkdir -m 0700 /var/lib/provision-case
  grep '^bigred:' /etc/shadow | cut -d: -f2 >/var/lib/provision-case/bigred
  find /home/dave/.config -type f -exec sha256sum {} + | sort >/var/lib/provision-case/dave
  ;;
custom)
  # 改成實際發佈的版本，安裝器才能下載；run.sh 不核對 VERSION 的校驗碼
  printf '0.1.1\n指定\n' >"$PROVISION_TEST_SET/VERSION"
  # xterm 與 vim 提供要隱藏的捷徑
  install_packages xdotool libgtk-3-bin xterm vim
  ;;
default) install_packages xdotool ;;
installer)
  # 安裝器固定使用假發佈的 9.9.1；9.9.2 是假發佈的最新版本
  printf '9.9.1\n指定\n' >"$PROVISION_TEST_SET/VERSION"
  # 沒有 sudo 權限的使用者；LXQt 的設定由 lxqt.sh 放入
  useradd -m -s /bin/bash -u 1003 eve
  chpasswd <<<"eve:$PROVISION_CASE_PASSWORD"
  install_packages xdotool python3
  fake_release
  ;;
esac
