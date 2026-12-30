#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

# 重開機後服務可能還在啟動
retry() {
  local _
  for _ in {1..60}; do
    ! "$@" || return 0
    sleep 1
  done
  return 1
}

# 內容的指紋；檔案不存在時失敗
digest() {
  cat "$@" | sha256sum | cut -d' ' -f1
}

alpine=false
group=sudo
if [[ -f /etc/alpine-release ]]; then
  alpine=true
  group=wheel
fi
environment=$PROVISION_TEST_ENVIRONMENT
case=$PROVISION_TEST_CASE
out=$PROVISION_TEST_OUTPUT
runs=("$out"/run-*.txt)

if [[ $case == empty-password ]]; then
  ! getent passwd bigred >/dev/null || fail "已建立 bigred"
  [[ ! -e /etc/chrony && ! -e /etc/profile.d/provision-motd.sh ]] || fail "檢查帶入值之前就改動了系統"
  echo "state: users=$(getent passwd | sha256sum)"
  exit
fi

# 提醒：使用公開預設密碼時是整趟的最後一行，且只有一次
for file in "${runs[@]}"; do
  if [[ $case == custom ]]; then
    ! grep -q '^提醒：' "$file" || fail "$file 不應提醒"
    ! grep -qF -- "$PROVISION_BIGRED_PASSWORD" "$file" || fail "$file 含有密碼"
  else
    [[ $(tail -n 1 "$file") == 提醒：* ]] || fail "$file 的最後一行不是提醒"
    [[ $(grep -c '^提醒：' "$file") == 1 ]] || fail "$file 的提醒不是一次"
  fi
done

if [[ $case == fails-midway ]]; then
  for file in "${runs[@]}"; do
    ! grep -q '已完成一鍵基準設定' "$file" || fail "$file 不應回報完成"
  done
  [[ ! -e /etc/sudoers.d/20-provision-nopasswd ]] || fail "ssh 失敗後仍執行了 sudo"
  echo "state: user=$(getent passwd bigred)"
  exit
fi
for file in "${runs[@]}"; do
  grep -q '^成功：已完成一鍵基準設定' "$file" || fail "$file 沒有回報完成"
done

# 每個環境都要就位的軟體與設定檔
[[ $(id -u bigred) == 1001 && " $(id -nG bigred) " == *" $group "* ]] || fail "bigred 不符"
(cd / && su bigred -c 'sudo -k; sudo -n id -u') 2>/dev/null | grep -qx 0 || fail "bigred 不能免密碼使用 sudo"
[[ $(grep '^root:' /etc/shadow | cut -d: -f2) == [\!\*]* ]] || fail "root 沒有鎖定"
[[ $(readlink /etc/localtime) == "/usr/share/zoneinfo/${PROVISION_TIMEZONE:-Asia/Taipei}" ]] || fail "時區不符"
[[ $(grep -E '^(server|pool|peer) ' /etc/chrony/chrony.conf) == "server ${PROVISION_NTP_SERVER:-tock.stdtime.gov.tw} iburst" ]] ||
  fail "校時伺服器不符"
[[ ! -e /swapfile ]] || fail "一鍵基準不應啟用 swap"
files=(/etc/profile.d/provision-*.sh /etc/sudoers.d/*provision* /etc/sysctl.d/zz-provision-network.conf
  /etc/ssh/sshd_config.d/00-provision.conf /etc/ssh/ssh_config.d/00-provision.conf /usr/local/sbin/provision-*
  /etc/chrony/chrony.conf)
if $alpine; then
  files+=(/etc/apk/repositories)
  [[ $(grep -Ec '^[^#]' /etc/apk/repositories) == 2 ]] || fail "套件來源不符"
else
  mirror=${PROVISION_APT_MIRROR:-http://tw.archive.ubuntu.com/ubuntu/}
  uris=$(apt-get --print-uris update)
  [[ $(sed -n "s|^'\(.*/\)dists/.*|\1|p" <<<"$uris" | sort -u) == "$mirror" ]] || fail "apt 鏡射站不符"
  settings=$(apt-config dump)
  grep -qxF 'APT::Periodic::Unattended-Upgrade "0";' <<<"$settings" || fail "自動更新沒有停用"
  locales=$(locale -a)
  grep -qi '^zh_TW.utf-\?8$' <<<"$locales" || fail "沒有 zh_TW 語系"
  grep -qx 'LANG=en_US.UTF-8' /etc/default/locale || fail "系統語系不符"
  grep -qx 'XKBLAYOUT="us"' /etc/default/keyboard || fail "鍵盤不符"
  files+=(/etc/rc.local /etc/systemd/system/rc-local.service)
fi
echo "state: files=$(digest "${files[@]}")"
echo "state: shadow=$(digest /etc/shadow)"

if [[ $environment == container ]]; then
  for text in 'SSH 金鑰' 'swap' '核心參數' 'guest agent' 'MKS 儀表板'; do
    grep -q "^略過：.*$text" "${runs[0]}" || fail "沒有標明略過 $text"
  done
  [[ -z $(find /etc/ssh /home /root -name 'ssh_host_*' -o -name 'id_rsa*') ]] || fail "留下了 SSH 金鑰"
  exit
fi

# 立即生效且重開機後仍有效
[[ $(</proc/sys/net/ipv4/ip_forward) == 1 ]] || fail "沒有開啟 IPv4 轉送"
for name in all default eth0 ens3 enp0s3; do
  [[ ! -e /proc/sys/net/ipv6/conf/$name || $(<"/proc/sys/net/ipv6/conf/$name/disable_ipv6") == 1 ]] ||
    fail "$name 沒有停用 IPv6"
done
[[ -z $(ip -6 -o addr show) ]] || fail "仍有 IPv6 位址"
has_default_route() {
  [[ -n $(ip -4 route show default) ]]
}
retry has_default_route || fail "沒有預設路由"
retry getent hosts dl-cdn.alpinelinux.org >/dev/null || fail "不能解析名稱"
[[ -z $(awk 'NR > 1' /proc/swaps) || $environment == system-container ]] || fail "仍有啟用中的 swap"
while IFS=: read -r user _ _ _ _ home _; do
  [[ $home == /home/* && -d $home ]] || continue
  [[ -s $home/.ssh/id_rsa ]] || fail "$user 沒有 SSH 金鑰"
done </etc/passwd
echo "state: keys=$(digest /etc/ssh/ssh_host_*_key /home/*/.ssh/id_rsa)"
retry su - bigred -c 'ssh -n -o BatchMode=yes -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR bigred@127.0.0.1 true' >/dev/null 2>&1 ||
  fail "bigred 不能以金鑰登入自己"

if $alpine; then
  for name in chronyd local sshd; do
    retry rc-service --quiet "$name" status || fail "$name 沒有執行"
    [[ -L /etc/runlevels/default/$name ]] || fail "$name 沒有設為開機啟動"
  done
  [[ $(awk '$1 == "nameserver" { printf "%s ", $2 }' /etc/resolv.conf) == '168.95.1.1 8.8.8.8 ' ]] || fail "DNS 不符"
else
  for name in chrony rc-local; do
    retry systemctl is-active --quiet "$name.service" || fail "$name 沒有執行"
    systemctl is-enabled --quiet "$name.service" || fail "$name 沒有設為開機啟動"
  done
  ! dpkg-query -W -f '${db:Status-Status}\n' cloud-init cloud-init-base 2>/dev/null | grep -qx installed || fail "cloud-init 仍在"
  [[ ! -e /etc/cloud && ! -e /var/lib/cloud ]] || fail "cloud-init 的設定或狀態仍在"
fi

if [[ $environment == vm ]]; then
  if $alpine; then
    retry rc-service --quiet qemu-guest-agent status || fail "guest agent 沒有執行"
  else
    retry systemctl is-active --quiet qemu-guest-agent mks || fail "guest agent 或 MKS 儀表板沒有執行"
    grep -rqx 'ClientIdentifier=mac' /run/systemd/network || fail "netplan 沒有改以網卡位址識別"
    echo "state: netplan=$(digest /etc/netplan/90-provision.yaml)"
    # netplan 是最後一步：它的結果之後只剩整趟的結果與提醒
    [[ $(tail -n 3 "${runs[0]}" | head -n 1) == *DHCP* ]] || fail "netplan 不是最後一步"
  fi
  dashboard_is_shown() {
    tr -d '\0' </dev/vcs1 | grep -aqF 'Micro Kube System'
  }
  retry dashboard_is_shown || fail "tty1 沒有顯示 MKS 儀表板"
fi

for file in "$out"/login-*.txt; do
  [[ -f $file ]] || continue
  grep -qF 'WARNING: default password' "$file" || fail "$file 沒有提醒"
  grep -q '^  Micro Kube System$' "$file" || fail "$file 沒有登入訊息"
done
