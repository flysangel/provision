#!/usr/bin/env bash
set -euo pipefail

saved=/var/lib/provision-case

# 剛開機時背景工作可能占用鎖，所以重試；有 TERM 時 26.04 的部分套件會設定失敗
install() {
  local _
  for _ in {1..30}; do
    ! apt-get update || break
    sleep 5
  done
  env -u TERM DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    -o DPkg::Lock::Timeout=300 "$@"
}

case $PROVISION_TEST_CASE in
existing | reset)
  useradd -m -s /bin/bash -u 1001 bigred
  chpasswd <<<"bigred:old-public-test-value"
  useradd -m -s /bin/bash -u 1002 dave
  runuser -u dave -- mkdir -p /home/dave/.config/xfce4 /home/dave/.config/fcitx5
  runuser -u dave -- tee /home/dave/.config/xfce4/helpers.rc >/dev/null <<<'WebBrowser=custom-browser'
  runuser -u dave -- tee /home/dave/.config/xfce4/custom >/dev/null <<<'dave'
  runuser -u dave -- tee /home/dave/.config/fcitx5/profile >/dev/null <<<'# dave'
  # 留下原本的內容，由驗證腳本比對
  mkdir -p "$saved"
  chmod 0700 "$saved"
  getent shadow bigred | cut -d: -f2 >"$saved/hash"
  cp -a /home/dave/.config "$saved/dave"
  ;;
other-desktop)
  # 替身：只安裝工作階段程式並選擇它，就等於主機已有 LXQt
  install lxqt-session
  update-alternatives --install /usr/bin/x-session-manager x-session-manager /usr/bin/startlxqt 50
  update-alternatives --set x-session-manager /usr/bin/startlxqt
  ;;
custom)
  # gtk-launch、xrandr 與找視窗的工具
  install xdotool libgtk-3-bin x11-xserver-utils
  ;;
default)
  install xdotool
  ;;
esac
