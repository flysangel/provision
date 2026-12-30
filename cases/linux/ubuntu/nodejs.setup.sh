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

case $PROVISION_TEST_CASE in
other-major)
  update
  apt_get install --no-install-recommends nodejs npm libnode-dev
  # 由驗證腳本比對輸出寫明原本的版本
  mkdir -p /var/lib/provision-case
  /usr/bin/node --version >/var/lib/provision-case/nodejs
  ;;
local-node)
  # nodejs.verify.sh 比對相同的內容
  mkdir -p /usr/local/bin
  printf '%s\n' '#!/bin/sh' 'echo v0.0.1' >/usr/local/bin/node
  chmod 755 /usr/local/bin/node
  ;;
bad-fingerprint)
  library=$PROVISION_TEST_SET/lib/nodejs.sh
  wrong=$(printf '%040d' 0)
  sed -i -E "s/ expected=[0-9A-F]{40} / expected=$wrong /" "$library"
  grep -q " expected=$wrong " "$library" || {
    echo "錯誤：沒有改到 NodeSource 的金鑰指紋" >&2
    exit 1
  }
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
