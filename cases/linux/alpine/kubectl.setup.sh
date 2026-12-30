#!/usr/bin/env bash
set -euo pipefail

mkdir -p /usr/local/bin

# 假的舊版；kubectl.verify.sh 比對相同的內容
old_kubectl() {
  printf '%s\n' '#!/bin/sh' "echo 'Client Version: v0.0.1'" >/usr/local/bin/kubectl
  chmod 755 /usr/local/bin/kubectl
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
  apk --wait 600 add --no-cache kubeadm kubelet kubectl
  # 由驗證腳本比對版本沒有改變
  mkdir -p /var/lib/provision-case
  apk info -v 2>/dev/null | grep '^kubectl-[0-9]' >/var/lib/provision-case/kubectl
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
