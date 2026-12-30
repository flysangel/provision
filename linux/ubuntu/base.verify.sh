#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

alpine=false
[[ ! -f /etc/alpine-release ]] || alpine=true
environment=$PROVISION_TEST_ENVIRONMENT
out=$PROVISION_TEST_OUTPUT

# 重開機後服務可能還在啟動
retry() {
  local _
  for _ in {1..60}; do
    ! "$@" || return 0
    sleep 1
  done
  return 1
}

commands=(sudo bash ssh ssh-keygen sshpass jq nano tree wget curl dialog git shellcheck tini getfacl 7z envsubst
  inotifywait nc dig ip ping traceroute ps)
if $alpine; then
  commands+=(yq grep find ls lsblk strings mkfs.ext4)
  for name in grep find ls; do
    [[ $("$name" --version 2>&1) == *GNU* ]] || fail "$name 不是 GNU 版"
  done
  [[ $(cat /etc/motd) == '' ]] || fail "/etc/motd 不是空的"
else
  commands+=(ifconfig iftop)
  for file in /etc/update-motd.d/*; do
    [[ ! -f $file || ! -x $file ]] || fail "$file 仍會執行"
  done
fi
for name in "${commands[@]}"; do
  command -v "$name" >/dev/null || fail "沒有命令 $name"
done
[[ -f /usr/share/bash-completion/bash_completion ]] || fail "沒有 bash 補全"
echo "state: commands=${#commands[@]}"
echo "state: motd=$(sha256sum </etc/profile.d/provision-motd.sh)"

for file in "$out"/login-*.txt; do
  [[ -f $file ]] || continue
  [[ $(grep -c '^  Micro Kube System$' "$file") == 1 ]] || fail "$file 沒有登入訊息"
  ! grep -q '^Welcome to' "$file" || fail "$file 仍有系統原本的登入訊息"
done

if $alpine; then
  if [[ $environment == container ]]; then
    grep -q '^略過：.*不設定 DNS' "$out/run-1.txt" || fail "沒有標明略過 DNS"
    ! grep -q provision /etc/resolv.conf /etc/udhcpc/udhcpc.conf 2>/dev/null || fail "容器內不應設定 DNS"
  else
    actual=$(awk '$1 == "nameserver" { printf "%s ", $2 }' /etc/resolv.conf)
    if [[ ${PROVISION_DNS:-} == dhcp ]]; then
      # DHCP 給的是實測環境自己的私有位址
      [[ $actual == 10.* ]] || fail "DNS 是 $actual，不是 DHCP 給的值"
      ! grep -q 'BEGIN provision' /etc/dhcpcd.conf /etc/udhcpc/udhcpc.conf || fail "DHCP 用戶端的設定沒有還原"
    else
      [[ $actual == "${PROVISION_DNS:-168.95.1.1 8.8.8.8} " ]] || fail "DNS 是 $actual"
    fi
    echo "state: dns=$actual"
  fi
fi

if [[ $environment != vm ]]; then
  for file in "$out"/run-*.txt; do
    [[ $(grep -Ec '^略過：.*(guest agent|MKS 儀表板)' "$file") == 2 ]] || fail "$file 沒有標明略過只有 VM 才做的步驟"
  done
  [[ ! -e /mks && ! -e /etc/systemd/system/mks.service ]] || fail "留下了 MKS 儀表板"
  ! grep -qs /mks/ /etc/inittab || fail "inittab 含有儀表板"
  ! command -v qemu-ga >/dev/null || fail "安裝了 guest agent"
  if [[ $environment == container ]]; then
    for file in "$out"/run-*.txt; do
      grep -q '^略過：.*不產生 SSH 金鑰' "$file" || fail "$file 沒有標明略過產生 SSH 金鑰"
    done
    keys=$(find / -xdev -type f \( -name 'ssh_host_*' -o -name 'id_*' \) -path '*ssh*')
    [[ -z $keys ]] || fail "留下了 SSH 金鑰：$keys"
  fi
  exit
fi

[[ $(</mks/dialog/case.info) == 'provision custom line' ]] || fail "自訂的顯示內容被更動"
if $alpine; then
  retry rc-service --quiet qemu-guest-agent status || fail "guest agent 沒有執行"
  [[ -L /etc/runlevels/default/qemu-guest-agent ]] || fail "guest agent 沒有設為開機啟動"
  ! ls /etc/runlevels/*/cloud-getty >/dev/null 2>&1 || fail "cloud-getty 仍在開機流程"
  grep -q '^tty2:' /etc/inittab || fail "沒有保留 tty2 登入"
  echo "state: tty=$(sha256sum </etc/inittab)"
else
  retry systemctl is-active --quiet qemu-guest-agent || fail "guest agent 沒有執行"
  retry systemctl is-active --quiet mks.service || fail "mks.service 沒有執行"
  [[ $(systemctl is-enabled mks.service) == enabled ]] || fail "mks.service 沒有設為開機啟動"
  ! systemctl is-active --quiet getty@tty1.service || fail "getty@tty1 仍在執行"
  echo "state: tty=$(sha256sum </etc/systemd/system/mks.service)"
fi

screen_has() {
  tr -d '\0' </dev/vcs1 | grep -aqF -- "$1"
}
for text in 'Micro Kube System' "Hostname  : $(hostname)" 'CPU usage' 'Gateway   : 10.0.2.2' 'provision custom line'; do
  retry screen_has "$text" || fail "tty1 沒有顯示：$text"
done
echo "state: dashboard=$(sha256sum </mks/bin/dashboard.sh)"
