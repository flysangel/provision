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

case $PROVISION_TEST_CASE in
replace)
  # 假的舊版本套件
  work=$(mktemp -d)
  mkdir -p "$work/package/DEBIAN"
  printf '%s\n' 'Package: gitkraken' 'Version: 0.0.1' 'Architecture: amd64' \
    'Maintainer: provision-test <test@localhost>' 'Description: fake package for testing' \
    >"$work/package/DEBIAN/control"
  dpkg-deb --root-owner-group --build "$work/package" "$work/gitkraken.deb"
  dpkg -i "$work/gitkraken.deb"
  rm -rf "$work"
  ;;
unknown-version)
  # 只有查詢固定網址的轉址時回傳沒有版本的網址，其他呼叫交給原本的 curl
  install -D -m 0755 /dev/stdin /usr/local/bin/curl <<'EOF'
#!/bin/sh
redirect=
fixed=
for argument in "$@"; do
  case $argument in
  *'%{redirect_url}'*) redirect=1 ;;
  https://release.gitkraken.com/linux/gitkraken-amd64.deb) fixed=1 ;;
  esac
done
if [ -n "$redirect" ] && [ -n "$fixed" ]; then
  printf '%s' https://release.gitkraken.dev/gkd/latest/gitkraken-amd64.deb
  exit 0
fi
exec /usr/bin/curl "$@"
EOF
  ;;
desktop)
  install_packages xdotool libgtk-3-bin
  # 建立使用者 bigred 與遠端桌面
  sh "$PROVISION_TEST_SET/run.sh" ubuntu/xfce.sh
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
