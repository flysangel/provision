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

# 放入假的舊版；驗證腳本會比對相同的內容
old_kind() {
  mkdir -p /usr/local/bin
  printf '%s\n' '#!/bin/sh' "echo 'kind v0.0.1 go1.0'" >/usr/local/bin/kind
  chmod 755 /usr/local/bin/kind
}

case $PROVISION_TEST_CASE in
network | network-nested)
  # 與 podman.sh 相同的套件
  packages=(podman skopeo buildah catatonit)
  if [[ $(. /etc/os-release && echo "$VERSION_ID") == 22.04 ]]; then
    packages+=(containernetworking-plugins golang-github-containernetworking-plugin-dnsname)
  else
    packages+=(netavark aardvark-dns nftables)
  fi
  update
  apt_get install --no-install-recommends "${packages[@]}"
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
