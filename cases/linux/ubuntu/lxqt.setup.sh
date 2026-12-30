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
esac
