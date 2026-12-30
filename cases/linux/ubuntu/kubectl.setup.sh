#!/usr/bin/env bash
set -euo pipefail

mkdir -p /usr/local/bin

# 假的舊版；kubectl.verify.sh 比對相同的內容
old_kubectl() {
  printf '%s\n' '#!/bin/sh' "echo 'Client Version: v0.0.1'" >/usr/local/bin/kubectl
  chmod 755 /usr/local/bin/kubectl
}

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
replace)
  old_kubectl
  ;;
bad-checksum)
  old_kubectl
  library=$PROVISION_TEST_SET/lib/tools.sh
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^(kubectl[|][^|]*[|])[0-9a-f]{64}[|]/\1$wrong|/" "$library"
  grep -q "^kubectl|[^|]*|$wrong|" "$library" || {
    echo "錯誤：沒有改到 kubectl 的校驗碼" >&2
    exit 1
  }
  ;;
node)
  url=https://pkgs.k8s.io/core:/stable:/v1.37/deb/
  key=/etc/apt/keyrings/provision-kubernetes.asc
  install -d -m 755 /etc/apt/keyrings
  curl -fsSL --retry 5 --connect-timeout 30 -o "$key" "${url}Release.key"
  chmod 644 "$key"
  echo "deb [signed-by=$key] $url /" >/etc/apt/sources.list.d/provision-kubernetes.list
  update
  apt_get install --no-install-recommends kubeadm=1.37.2-1.1 kubelet=1.37.2-1.1 kubectl=1.37.2-1.1
  # 由驗證腳本比對版本沒有改變
  mkdir -p /var/lib/provision-case
  dpkg-query -W -f '${Version}\n' kubectl >/var/lib/provision-case/kubectl
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
