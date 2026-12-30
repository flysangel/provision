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
bad-fingerprint)
  table=$PROVISION_TEST_SET/lib/apt-source.sh
  wrong=$(printf '%040d' 0)
  sed -i -E "s/^([[:space:]]*'lens\|.*\|)[0-9A-F]{40}'\$/\1$wrong'/" "$table"
  grep -q "^[[:space:]]*'lens|.*|$wrong'\$" "$table"
  ;;
desktop)
  install_packages xdotool libgtk-3-bin
  # 建立使用者 bigred 與可從遠端登入的桌面
  sh "$PROVISION_TEST_SET/run.sh" ubuntu/xfce.sh
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
