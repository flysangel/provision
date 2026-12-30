#!/usr/bin/env bash
set -euo pipefail

# 放入假的舊版；驗證腳本會比對相同的內容
old_kind() {
  mkdir -p /usr/local/bin
  printf '%s\n' '#!/bin/sh' "echo 'kind v0.0.1 go1.0'" >/usr/local/bin/kind
  chmod 755 /usr/local/bin/kind
}

case $PROVISION_TEST_CASE in
network | network-nested)
  # 與 podman.sh 相同的套件與服務
  apk --wait 600 add --no-cache podman skopeo buildah catatonit nftables
  [[ -L /etc/runlevels/default/cgroups || -L /etc/runlevels/boot/cgroups ]] || rc-update add cgroups default
  rc-service --quiet cgroups status >/dev/null 2>&1 || rc-service cgroups start
  ;;
replace)
  old_kind
  ;;
bad-checksum)
  old_kind
  library=$PROVISION_TEST_SET/lib/tools.sh
  zeros=$(printf '%064d' 0)
  sed -i -E "s/^(kind\|[^|]*\|)[0-9a-f]{64}\|/\1$zeros|/" "$library"
  grep -q "^kind|[^|]*|$zeros|" "$library" || {
    echo "錯誤：沒有改到 kind 的校驗碼" >&2
    exit 1
  }
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
