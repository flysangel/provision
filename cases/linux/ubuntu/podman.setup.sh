#!/usr/bin/env bash
set -euo pipefail

apt_get() {
  env -u TERM DEBIAN_FRONTEND=noninteractive apt-get -q -y -o DPkg::Lock::Timeout=600 "$@"
}

# 清單的鎖不適用 DPkg::Lock::Timeout，所以重試
update() {
  for _ in {1..60}; do
    ! apt_get -o APT::Update::Error-Mode=any update || return 0
    sleep 5
  done
  return 1
}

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
  update
  apt_get install --no-install-recommends docker.io
  systemctl enable --now docker.service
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
