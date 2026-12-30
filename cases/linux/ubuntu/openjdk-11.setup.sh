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
other-version)
  update
  apt_get install --no-install-recommends openjdk-8-jdk
  # 由驗證腳本比對預設的 java 沒有改變
  [[ -x /usr/bin/java ]] || {
    echo "錯誤：安裝 openjdk-8-jdk 後沒有 /usr/bin/java" >&2
    exit 1
  }
  mkdir -p /var/lib/provision-case
  readlink -f /usr/bin/java >/var/lib/provision-case/java
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
