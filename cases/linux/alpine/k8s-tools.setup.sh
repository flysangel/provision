#!/usr/bin/env bash
set -euo pipefail

case $PROVISION_TEST_CASE in
node)
  apk --wait 600 add --no-cache kubeadm kubelet kubectl
  # 由驗證腳本比對沒有改變
  mkdir -p /var/lib/provision-case
  /usr/bin/kubectl version --client >/var/lib/provision-case/kubectl
  ;;
bad-checksum)
  library=$PROVISION_TEST_SET/lib/tools.sh
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^(helm\|[^|]*\|)[0-9a-f]{64}\|/\1$wrong|/" "$library"
  grep -q "^helm|[^|]*|$wrong|" "$library"
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
