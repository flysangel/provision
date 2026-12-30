#!/usr/bin/env bash
# provision:summary 基礎系統初始化：登入訊息、常用工具、guest agent、MKS 儀表板與 DNS
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/base.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/base.sh"

provision_require_root
provision_no_args "$@"
dns=$(provision_value PROVISION_DNS)
environment=$(provision_environment)
changed=false

# 記下前一次 provision_write_file 是否有改動
note_change() {
  ((PROVISION_CHANGED == 0)) || changed=true
}

install_packages() {
  local package
  for package in "$@"; do
    _provision_is_installed "$package" || changed=true
  done
  provision_install "$@"
}

# write_block <檔案> <內容>：把標記包住的內容放在最前面；內容是空的時移除
write_block() {
  local file=$1 block=$2 rest
  [[ -f $file ]] || return 0
  rest=$(sed '/^# BEGIN provision$/,/^# END provision$/d' "$file" && echo x)
  provision_write_file "$file" 0644 < <(
    [[ -z $block ]] || printf '# BEGIN provision\n%s\n# END provision\n' "$block"
    printf '%s' "${rest%x}"
  )
  note_change
}

# 讓執行中的 DHCP 用戶端重新讀取設定並更新租約
reload_dhcp() {
  local file name
  for file in /run/dhcpcd/*.pid; do
    [[ -f $file ]] || continue
    name=${file##*/}
    name=${name%.pid}
    # 名稱可能是 <介面>-4 或 <介面>-6
    dhcpcd -n "${name%-[46]}" >/dev/null 2>&1 || true
  done
  killall -USR1 udhcpc 2>/dev/null || true
}

set_fixed_dns() {
  local content address
  content='# 由 provision 的 base.sh 產生'
  for address in $dns; do
    content+=$'\n'"nameserver $address"
  done
  write_block /etc/dhcpcd.conf 'nohook resolv.conf'
  write_block /etc/udhcpc/udhcpc.conf 'RESOLV_CONF="no"'
  # 執行中的用戶端仍用舊設定時會改寫檔案，所以先讓它重新讀取，並確認內容維持不變
  if [[ $(</etc/resolv.conf) != "$content" ]]; then
    reload_dhcp
    sleep 3
  fi
  for _ in {1..5}; do
    provision_write_file /etc/resolv.conf 0644 <<<"$content"
    ((PROVISION_CHANGED == 1)) || break
    changed=true
    sleep 2
  done
  [[ $(</etc/resolv.conf) == "$content" ]] || provision_die "/etc/resolv.conf 被其他程式改寫"
}

set_dhcp_dns() {
  local before=$changed
  changed=false
  write_block /etc/dhcpcd.conf ''
  write_block /etc/udhcpc/udhcpc.conf ''
  if $changed || grep -q '由 provision 的 base.sh 產生' /etc/resolv.conf; then
    changed=true
    reload_dhcp
    for _ in {1..20}; do
      grep -q '由 provision 的 base.sh 產生' /etc/resolv.conf || break
      sleep 1
    done
    if grep -q '由 provision 的 base.sh 產生' /etc/resolv.conf; then
      echo "說明：DHCP 還沒有給 DNS，下次取得租約或重開機時生效"
    fi
  else
    changed=$before
  fi
}

set_guest_agent() {
  install_packages qemu-guest-agent
  if [[ -e /dev/virtio-ports/org.qemu.guest_agent.0 ]]; then
    provision_service qemu-guest-agent
  else
    provision_skip "這台 VM 沒有 guest agent 的通道，不啟動 qemu-guest-agent"
  fi
}

set_dashboard() {
  local service runlevel content
  provision_base_dashboard_program
  note_change
  local program_changed=$PROVISION_CHANGED

  # 雲端映像的 cloud-getty 每次開機都改寫 inittab 的 tty1
  for service in /etc/runlevels/*/cloud-getty; do
    [[ -L $service ]] || continue
    runlevel=${service%/*}
    rc-update del cloud-getty "${runlevel##*/}"
    changed=true
  done
  # tty1 固定放在最後，重跑的結果才相同；保留 tty2 登入
  content=$(grep -v '^tty1:' /etc/inittab)
  if ! grep -q '^tty2:' <<<"$content"; then
    content+=$'\n''tty2::respawn:/sbin/getty 38400 tty2 linux'
  fi
  provision_write_file /etc/inittab 0644 <<<"$content"$'\n''tty1::respawn:/mks/bin/dashboard.sh'
  note_change
  if ((PROVISION_CHANGED == 1)); then
    kill -HUP 1
  elif ((program_changed == 1)); then
    pkill -f /mks/bin/dashboard.sh || true
  fi
  for _ in {1..30}; do
    ! pgrep -f /mks/bin/dashboard.sh >/dev/null || return 0
    sleep 1
  done
  provision_die "MKS 儀表板沒有執行"
}

provision_run alpine/apk.sh

install_packages sudo bash bash-completion openssh-client openssh-keygen sshpass jq nano tree wget curl dialog git \
  shellcheck tini acl 7zip gettext inotify-tools netcat-openbsd bind-tools iproute2 iputils procps-ng \
  yq-go grep findutils coreutils util-linux binutils e2fsprogs

provision_base_motd
note_change
provision_write_file /etc/motd 0644 </dev/null
note_change

if [[ $environment == none ]]; then
  provision_skip "沒有服務管理程式，DNS 由容器引擎管理，不設定 DNS"
  provision_skip "沒有服務管理程式，不產生 SSH 金鑰"
elif [[ $dns == dhcp ]]; then
  set_dhcp_dns
else
  set_fixed_dns
fi

if [[ $environment == vm ]]; then
  set_guest_agent
  set_dashboard
else
  provision_skip "不是 VM，不安裝 guest agent"
  provision_skip "不是 VM，不安裝 MKS 儀表板"
fi

if $changed; then
  provision_ok "已完成基礎系統初始化"
else
  provision_skip "基礎系統已是預期的狀態"
fi
