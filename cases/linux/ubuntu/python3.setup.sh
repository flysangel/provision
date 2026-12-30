#!/usr/bin/env bash
set -euo pipefail

case $PROVISION_TEST_CASE in
existing-config)
  # python3.verify.sh 確認 timeout 被取代、其他設定保留，且收回群組的寫入權限
  printf '%s\n' \
    '[global]' 'disable-pip-version-check = true' 'timeout = 5' '' \
    '[install]' 'no-compile = true' >/etc/pip.conf
  chmod 664 /etc/pip.conf
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
