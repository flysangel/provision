#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

config=/etc/netplan/90-provision.yaml
generated=/run/systemd/network
output=$PROVISION_TEST_OUTPUT

sha256sum --quiet -c /var/lib/provision-case/netplan.sha256 || fail "原本的 netplan 設定被改動"
merged=$(netplan get) || fail "netplan 設定無法合併"

if [[ $PROVISION_TEST_CASE == static ]]; then
  for file in "$output"/run-*.txt; do
    grep -q '^略過：' "$file" || fail "$file 沒有標明略過"
    ! grep -q '^成功：' "$file" || fail "$file 不應套用 netplan"
  done
  [[ ! -e $config ]] || fail "沒有使用 DHCP 的介面，不應寫入 $config"
  echo "state: config=none"
  exit
fi

grep -q '^成功：' "$output/run-1.txt" || fail "第一次執行沒有回報成功"
if [[ -f $output/run-2.txt ]]; then
  grep -q '^略過：.*不套用' "$output/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep -q '^成功：' "$output/run-2.txt" || fail "第二次執行不應套用 netplan"
fi

[[ $(stat -c '%U %a' "$config") == 'root 600' ]] || fail "$config 的權限不符"
for line in 'dhcp4: false' 'addresses:' 'routes:' '- to: default' 'via: ' 'nameservers:'; do
  grep -Eq "^# +$line" "$config" || fail "$config 的範本沒有 $line"
done
grep -Eq '^ +dhcp-identifier: "?mac"?$' <<<"$merged" || fail "合併後的設定沒有 dhcp-identifier"
! grep -q 'br-case' "$config" || fail "沒有使用 DHCP 的介面也被寫入"

# 重開機後網路可能還在啟動
for _ in {1..60}; do
  [[ -z $(ip -4 route show default) ]] || break
  sleep 1
done
interface=$(ip -4 route show default | awk 'NR == 1 { for (i = 1; i < NF; i++) if ($i == "dev") print $(i + 1) }')
[[ -n $interface ]] || fail "沒有預設路由"
[[ -n $(ip -4 -o address show dev "$interface" scope global) ]] || fail "$interface 沒有 IPv4 位址"

dhcp=$(grep -lxE 'DHCP=(ipv4|yes)' "$generated"/10-netplan-*.network) || fail "沒有使用 DHCP 的介面"
mac=$(grep -lx 'ClientIdentifier=mac' "$generated"/10-netplan-*.network) || fail "沒有介面以網卡位址識別"
[[ $dhcp == "$mac" ]] || fail "以網卡位址識別的介面與使用 DHCP 的介面不同：$mac"
[[ -f $generated/10-netplan-br-case.network ]] || fail "沒有產生 br-case 的設定"
# 前置只寫檔不套用，所以 br-case 存在代表 netplan 真的套用過
[[ -d /sys/class/net/br-case ]] || fail "netplan 沒有套用"

echo "state: config=$(sha256sum <"$config")"
echo "state: generated=$mac"
echo "state: interface=$interface"
