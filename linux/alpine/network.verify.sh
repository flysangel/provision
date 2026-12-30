#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

digest() {
  sha256sum "$1" | cut -d' ' -f1
}

# 讀取核心參數，與預期不同就失敗
expect() {
  local name=$1 expected=$2 value
  value=$(<"/proc/sys/net/$name") || fail "無法讀取 $name"
  [[ $value == "$expected" ]] || fail "$name 是 $value，應為 $expected"
  echo "state: $name=$value"
}

config=/etc/sysctl.d/zz-provision-network.conf
lines=('net/ipv4/ip_forward = 1'
  net/ipv4/conf/{all,default}/{accept,send}'_redirects = 0'
  -net/ipv6/conf/{all,default,lo}'/disable_ipv6 = 1')
for path in /sys/class/net/*; do
  [[ -d $path ]] || continue
  lines+=("-net/ipv4/conf/${path##*/}/"{accept,send}'_redirects = 0')
done
for line in "${lines[@]}"; do
  grep -qxF -e "$line" "$config" || fail "$config 沒有 $line"
done
echo "state: config=$(digest "$config")"

# 第一次有改動；第二次沒有改動，所以標明略過而不回報成功
grep -q '^成功：' "$PROVISION_TEST_OUTPUT/run-1.txt" || fail "第一次執行沒有回報成功"
second=$PROVISION_TEST_OUTPUT/run-2.txt
if [[ -e $second ]]; then
  grep -q '^略過：網路參數' "$second" || fail "第二次執行沒有標明略過"
  ! grep -q '^成功：' "$second" || fail "第二次執行沒有改動，卻回報成功"
fi

if [[ $PROVISION_TEST_ENVIRONMENT == container ]]; then
  for file in "$PROVISION_TEST_OUTPUT"/run-*.txt; do
    grep -q '^略過：.*不套用核心參數' "$file" || fail "$file 沒有標明略過套用核心參數"
  done
  [[ ! -e $second ]] || grep -q '^略過：網路參數的設定檔已是預期內容' "$second" || fail "第二次執行沒有略過設定檔"
  exit
fi

[[ ! -e $second ]] || grep -q '^略過：網路參數已經生效' "$second" || fail "第二次執行沒有略過"
[[ -L /etc/runlevels/boot/sysctl ]] || fail "sysctl 沒有設為開機啟動"

expect ipv4/ip_forward 1
for path in /proc/sys/net/ipv4/conf/*; do
  expect "ipv4/conf/${path##*/}/accept_redirects" 0
  expect "ipv4/conf/${path##*/}/send_redirects" 0
done
if [[ -d /proc/sys/net/ipv6 ]]; then
  for path in /proc/sys/net/ipv6/conf/*; do
    expect "ipv6/conf/${path##*/}/disable_ipv6" 1
  done
fi
if [[ -e /proc/net/if_inet6 ]] && grep . /proc/net/if_inet6 >&2; then
  fail "仍有 IPv6 位址"
fi
awk '$2 == "00000000" && $8 == "00000000" { found = 1 } END { exit !found }' /proc/net/route || fail "沒有 IPv4 預設路由"
