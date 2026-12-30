#!/usr/bin/env bash
# provision:summary 啟用 IPv4 轉送、關閉 ICMP redirect、停用 IPv6
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

config=/etc/sysctl.d/zz-provision-network.conf

# 讀回每個介面目前的值；核心沒有 IPv6 時沒有對應的檔案，不需檢查
in_effect() {
  local path
  [[ $(</proc/sys/net/ipv4/ip_forward) == 1 ]] || return 1
  for path in /proc/sys/net/ipv4/conf/*/{accept,send}_redirects; do
    [[ $(<"$path") == 0 ]] || return 1
  done
  for path in /proc/sys/net/ipv6/conf/*/disable_ipv6; do
    [[ ! -e $path || $(<"$path") == 1 ]] || return 1
  done
  ! grep -q . /proc/net/if_inet6 2>/dev/null
}

# default 只影響之後建立的介面，所以逐一列出目前的介面。
# 以斜線分隔，名稱含 . 的介面才不會被拆開；開頭的 - 讓開機時不存在的項目不算失敗
settings() {
  local LC_ALL=C path name
  echo 'net/ipv4/ip_forward = 1'
  for name in all default; do
    echo "net/ipv4/conf/$name/accept_redirects = 0"
    echo "net/ipv4/conf/$name/send_redirects = 0"
  done
  for path in /sys/class/net/*; do
    # bonding_masters 是檔案，不是介面
    [[ -d $path ]] || continue
    echo "-net/ipv4/conf/${path##*/}/accept_redirects = 0"
    echo "-net/ipv4/conf/${path##*/}/send_redirects = 0"
  done
  for name in all default lo; do
    echo "-net/ipv6/conf/$name/disable_ipv6 = 1"
  done
}

# BusyBox 的 sysctl 不支援開頭的 -
changed=0
_provision_is_installed procps-ng || changed=1
provision_install procps-ng
provision_write_file "$config" 644 < <(settings)
[[ $PROVISION_CHANGED == 0 ]] || changed=1

if [[ $(provision_environment) == none ]]; then
  provision_skip "沒有服務管理程式，不套用核心參數"
  if [[ $changed == 0 ]]; then
    provision_skip "網路參數的設定檔已是預期內容"
  else
    provision_ok "已寫入網路參數的設定檔"
  fi
  exit
fi

if [[ ! -L /etc/runlevels/boot/sysctl ]]; then
  rc-update add sysctl boot
  [[ -L /etc/runlevels/boot/sysctl ]] || provision_die "sysctl 沒有設為開機啟動"
  changed=1
fi

if [[ $changed == 0 ]] && in_effect; then
  provision_skip "網路參數已經生效"
  exit
fi

sysctl -q -p "$config" || provision_die "套用核心參數失敗"
in_effect || provision_die "網路參數沒有生效"
provision_ok "已套用網路參數"
