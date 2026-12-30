#!/usr/bin/env bash
set -euo pipefail

case $PROVISION_TEST_CASE in
other-version)
  apk --wait 600 add --no-cache openjdk11
  # 由驗證腳本比對預設的 java 沒有改變
  mkdir -p /var/lib/provision-case
  readlink -f /usr/bin/java >/var/lib/provision-case/java
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
