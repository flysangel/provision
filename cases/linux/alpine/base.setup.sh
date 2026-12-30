#!/usr/bin/env bash
set -euo pipefail

case $PROVISION_TEST_CASE in
dashboard)
  mkdir -p /mks/dialog
  echo 'provision custom line' >/mks/dialog/case.info
  ;;
dns-dhcp)
  # 先固定 DNS，才能確認改回採用 DHCP
  PROVISION_DNS='' sh "$PROVISION_TEST_SET/run.sh" alpine/base.sh
  grep -q 168.95.1.1 /etc/resolv.conf
  ;;
esac
