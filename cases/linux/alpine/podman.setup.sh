#!/usr/bin/env bash
set -euo pipefail

forward_dropped() {
  local rules
  for _ in {1..30}; do
    rules=$(iptables -S FORWARD) || rules=
    [[ $'\n'$rules$'\n' != *$'\n-P FORWARD DROP\n'* ]] || return 0
    sleep 1
  done
  return 1
}

case $PROVISION_TEST_CASE in
after-docker)
  # 沒有開啟轉送時啟動 Docker，它才會把 FORWARD 的預設改為丟棄
  echo 0 >/proc/sys/net/ipv4/ip_forward
  apk --wait 600 add --no-cache docker
  rc-update add docker default
  rc-service docker start
  forward_dropped || {
    echo "錯誤：Docker 沒有把 FORWARD 的預設改為丟棄" >&2
    exit 1
  }
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
