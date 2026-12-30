#!/usr/bin/env bash
# provision:summary DHCP 改以網卡位址識別，並附上靜態 IP 範本
# provision:environments vm
# provision:image-build no
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

config=/etc/netplan/90-provision.yaml

case $(provision_environment) in
none)
  provision_skip "沒有服務管理程式，不套用 netplan"
  exit 0
  ;;
system-container)
  provision_skip "系統容器的網路由主機管理，不套用 netplan"
  exit 0
  ;;
esac
if ! command -v netplan >/dev/null; then
  provision_skip "沒有安裝 netplan"
  exit 0
fi

# 每行是「區段、介面名稱、renderer」，以 tab 分隔。netplan get 的輸出固定縮排兩格；
# 名稱保留原本的引號，才能直接寫回 YAML
dhcp_interfaces() {
  netplan get | awk '
    function flush() {
      if (dhcp) print section "\t" id "\t" (renderer ? renderer : "default")
      dhcp = 0
      renderer = ""
      id = ""
    }
    /^  [^ ]/ {
      flush()
      section = $1
      sub(/:$/, "", section)
      if (section == "renderer") { global = $2; gsub(/"/, "", global) }
      wanted = section ~ /^(ethernets|bonds|bridges|vlans|wifis)$/
    }
    wanted && /^    [^ ].*:$/ {
      flush()
      id = substr($0, 5, length($0) - 5)
    }
    id != "" && /^      dhcp4: true$/ { dhcp = 1 }
    id != "" && /^      renderer: / { renderer = $2; gsub(/"/, "", renderer) }
    END {
      flush()
      print "global\t-\t" (global ? global : "networkd")
    }' | LC_ALL=C sort
}

render() {
  local i section=''
  cat <<EOF
# 由 provision 的 ubuntu/netplan.sh 產生，重新執行時會覆寫，請不要直接修改。
#
# 改用靜態 IP：
#   1. 把下方範本存成 /etc/netplan/95-static.yaml，去掉每行開頭的「# 」，換成自己的位址。
#   2. 執行 chmod 600 /etc/netplan/95-static.yaml
#   3. 執行 netplan apply
#
# network:
#   version: 2
#   ${sections[0]}:
#     ${ids[0]}:
#       dhcp4: false
#       addresses:
#         - 192.0.2.10/24
#       routes:
#         - to: default
#           via: 192.0.2.1
#       nameservers:
#         addresses:
#           - 192.0.2.53
network:
  version: 2
EOF
  for i in "${!ids[@]}"; do
    if [[ ${sections[i]} != "$section" ]]; then
      section=${sections[i]}
      printf '  %s:\n' "$section"
    fi
    printf '    %s:\n      dhcp-identifier: mac\n' "${ids[i]}"
  done
}

# networkd 使用的設定都已改用網卡位址
is_effective() {
  local id
  for id in "${ids[@]}"; do
    id=${id#[\"\']}
    id=${id%[\"\']}
    grep -qx 'ClientIdentifier=mac' "/run/systemd/network/10-netplan-$id.network" 2>/dev/null || return 1
  done
}

has_default_route() {
  [[ -n $(ip -4 route show default) ]]
}

# 套用後舊的路由可能還沒移除，所以連續 5 秒都有才算恢復
wait_default_route() {
  local deadline=$((SECONDS + 60)) stable=0
  while ((SECONDS < deadline)); do
    if has_default_route; then
      stable=$((stable + 1))
      ((stable < 5)) || return 0
    else
      stable=0
    fi
    sleep 1
  done
  return 1
}

# 沒有完成就還原；已開始套用時，也要套用還原後的設定
cleanup() {
  trap '' HUP INT TERM
  set +e
  if [[ $pending == 1 ]]; then
    if [[ -f $work/previous ]]; then
      cp -p "$work/previous" "$config"
    else
      rm -f "$config"
    fi
    netplan generate >"$work/log" 2>&1
    [[ $applying == 0 ]] || netplan apply >"$work/log" 2>&1
  fi
  rm -rf "$work"
}

interfaces=$(dhcp_interfaces) || provision_die "讀取 netplan 設定失敗"
global=$(awk -F '\t' '$1 == "global" { print $3 }' <<<"$interfaces")
sections=()
ids=()
while IFS=$'\t' read -r section id renderer; do
  [[ $section != global ]] || continue
  [[ $renderer != default ]] || renderer=$global
  if [[ $renderer == networkd ]]; then
    sections+=("$section")
    ids+=("$id")
  else
    provision_skip "$id 由 $renderer 管理，netplan 不支援改變它的 DHCP 識別方式"
  fi
done <<<"$interfaces"
if ((${#ids[@]} == 0)); then
  provision_skip "沒有由 systemd-networkd 管理且使用 DHCP 的 netplan 介面"
  exit 0
fi

pending=0
applying=0
work=$(mktemp -d)
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

render >"$work/new"
if cmp -s "$work/new" "$config" && is_effective; then
  chmod 0600 "$config"
  provision_skip "netplan 設定沒有需要改動的內容，不套用"
  exit 0
fi

[[ ! -f $config ]] || cp -p "$config" "$work/previous"
had_route=0
! has_default_route || had_route=1

# 套用時 SSH 可能中斷；忽略 HUP 並把輸出寫到檔案，才不會停在一半
trap '' HUP
pending=1
provision_write_file "$config" 0600 <"$work/new"
netplan generate || provision_die "netplan 設定無效，已還原"
applying=1
if ! netplan apply >"$work/log" 2>&1; then
  cat "$work/log" >&2 || true
  provision_die "套用 netplan 失敗，還原原本的設定"
fi
if [[ $had_route == 1 ]]; then
  wait_default_route || provision_die "套用 netplan 後 60 秒內沒有恢復預設路由，還原原本的設定"
fi
is_effective || provision_die "套用 netplan 後沒有改以網卡位址識別，還原原本的設定"
pending=0
provision_ok "DHCP 已改以網卡位址識別：${ids[*]}；靜態 IP 範本在 $config"
