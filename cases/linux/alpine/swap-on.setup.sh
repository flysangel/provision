#!/usr/bin/env bash
set -euo pipefail

case $PROVISION_TEST_CASE in
fresh)
  # 曾經停用過 swap 的主機：已註解的行、檔尾沒有換行、swap 服務不在開機流程
  printf '# /swapfile none swap sw 0 0' >>/etc/fstab
  rm -f /etc/runlevels/boot/swap
  ;;
already-active)
  (umask 077 && dd if=/dev/zero of=/case-swap bs=1M count=64)
  mkswap /case-swap
  swapon /case-swap
  ;;
no-space)
  available=$(df -Pk / | awk 'NR == 2 { print $4 }')
  # 只留下約 1 GiB
  if ((available > 1048576)); then
    fallocate -l "$(((available - 1048576) * 1024))" /case-fill
  fi
  ;;
esac

mkdir -p /var/lib/provision-case
cp /etc/fstab /var/lib/provision-case/fstab
