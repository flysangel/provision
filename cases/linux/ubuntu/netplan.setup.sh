#!/usr/bin/env bash
set -euo pipefail

# 只寫檔不套用，驗證腳本才能分辨受測腳本有沒有套用
umask 077
case $PROVISION_TEST_CASE in
dhcp)
  # 沒有使用 DHCP 的介面，不應被更動
  cat >/etc/netplan/60-case.yaml <<'EOF'
network:
  version: 2
  bridges:
    br-case:
      dhcp4: false
      addresses:
        - 192.0.2.10/24
      optional: true
EOF
  ;;
static)
  # 把全部網卡改為不使用 DHCP
  ids=$(netplan get | awk '
    /^  [^ ]/ { wanted = $1 == "ethernets:" }
    wanted && /^    [^ ].*:$/ { print substr($0, 5) }')
  [[ -n $ids ]]
  {
    printf 'network:\n  version: 2\n  ethernets:\n'
    while IFS= read -r id; do
      printf '    %s\n      dhcp4: false\n' "$id"
    done <<<"$ids"
  } >/etc/netplan/60-case.yaml
  ;;
esac

mkdir -p /var/lib/provision-case
sha256sum /etc/netplan/*.yaml >/var/lib/provision-case/netplan.sha256
