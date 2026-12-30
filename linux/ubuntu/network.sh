#!/usr/bin/env bash
# provision:summary 啟用 IPv4 轉送、關閉 ICMP redirect、停用 IPv6
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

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

has_default_route() {
  awk '$2 == "00000000" && $8 == "00000000" { found = 1 } END { exit !found }' /proc/net/route
}

changed=0

# 只寫 sysctl 時，systemd-networkd 會在重開機後重新打開網卡的 IPv6
for file in /run/systemd/network/*.network; do
  [[ -e $file ]] || continue
  dhcp=$(sed -n 's/^DHCP=//p' "$file" | tail -n 1)
  provision_write_file "/etc/systemd/network/${file##*/}.d/provision-no-ipv6.conf" 644 < <(
    printf '%s\n' '[Network]' 'LinkLocalAddressing=no' 'IPv6AcceptRA=no'
    if [[ $dhcp =~ ^(yes|true|ipv4|ipv6)$ ]]; then
      echo 'DHCP=ipv4'
    fi
  )
  [[ $PROVISION_CHANGED == 0 ]] || changed=1
done

# default 只影響之後建立的介面，所以另以萬用字元設定每個介面；萬用字元不會覆寫明確列出的項目
provision_write_file /etc/sysctl.d/zz-provision-network.conf 644 <<'EOF'
net.ipv4.ip_forward = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.*.accept_redirects = 0
net.ipv4.conf.*.send_redirects = 0
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
EOF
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

if [[ $changed == 0 ]] && in_effect; then
  provision_skip "網路參數已經生效"
  exit
fi

route=0
! has_default_route || route=1

systemctl restart systemd-sysctl.service || provision_die "套用核心參數失敗"
# 重新載入而不重新啟動 systemd-networkd，以免中斷連線
if systemctl is-active --quiet systemd-networkd.service; then
  networkctl reload || provision_die "重新載入 systemd-networkd 的設定失敗"
fi

# 重新載入後網卡在背景重新設定，連續三次符合才算完成
settled=0
for _ in {1..60}; do
  if in_effect && { [[ $route == 0 ]] || has_default_route; }; then
    settled=$((settled + 1))
  else
    settled=0
  fi
  [[ $settled != 3 ]] || break
  sleep 1
done
[[ $settled == 3 ]] || provision_die "網路參數沒有生效，或預設路由沒有恢復"
provision_ok "已套用網路參數"
