#!/usr/bin/env bash
# provision:summary 基礎系統初始化：登入訊息、常用工具、guest agent 與 MKS 儀表板
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/base.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/base.sh"

provision_require_root
provision_no_args "$@"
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

set_guest_agent() {
  install_packages qemu-guest-agent
  if [[ -e /dev/virtio-ports/org.qemu.guest_agent.0 ]]; then
    provision_service qemu-guest-agent.service
  else
    provision_skip "這台 VM 沒有 guest agent 的通道，不啟動 qemu-guest-agent"
  fi
}

set_dashboard() {
  local restart=0
  provision_base_dashboard_program
  note_change
  ((PROVISION_CHANGED == 0)) || restart=1
  provision_write_file /etc/systemd/system/mks.service 0644 <<'EOF'
[Unit]
Description=MKS dashboard on tty1
After=systemd-user-sessions.service plymouth-quit-wait.service getty@tty1.service
Conflicts=getty@tty1.service

[Service]
ExecStart=/mks/bin/dashboard.sh
StandardInput=tty
StandardOutput=tty
StandardError=journal
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  note_change
  if ((PROVISION_CHANGED == 1)); then
    systemctl daemon-reload
    restart=1
  fi
  if systemctl is-enabled --quiet getty@tty1.service 2>/dev/null; then
    systemctl disable --now getty@tty1.service
    changed=true
  fi
  ((restart == 0)) || systemctl restart mks.service
  provision_service mks.service
}

packages=(sudo bash bash-completion openssh-client sshpass jq nano tree wget curl dialog git shellcheck tini acl
  gettext-base inotify-tools netcat-openbsd bind9-dnsutils iproute2 iputils-ping traceroute procps net-tools iftop)
# 22.04 的 7zip 沒有 7z 命令；24.04 起沒有 p7zip-full 或只是過渡套件
if [[ $(. /etc/os-release && echo "$VERSION_ID") == 22.04 ]]; then
  packages+=(p7zip-full)
else
  packages+=(7zip)
fi
install_packages "${packages[@]}"

provision_base_motd
note_change
# 停用系統原本的動態登入訊息；套件更新後可能恢復，重跑時會再停用
for file in /etc/update-motd.d/*; do
  if [[ -f $file && -x $file ]]; then
    chmod a-x "$file"
    changed=true
  fi
done

if [[ $environment == none ]]; then
  provision_skip "沒有服務管理程式，不產生 SSH 金鑰"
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
