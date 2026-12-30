#!/usr/bin/env bash
# provision:summary 設定 SSH，並產生主機與使用者的金鑰
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/ssh.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/ssh.sh"

provision_require_root
provision_no_args "$@"

provision_install openssh-server openssh-client
provision_ssh_config
provision_ssh_install_keys_program
provision_ssh_check

if [[ $(provision_environment) == none ]]; then
  provision_skip "沒有服務管理程式，不產生 SSH 金鑰；容器第一次啟動時請執行 /usr/local/sbin/provision-ssh-keys"
  provision_skip "沒有服務管理程式，不啟動 sshd"
else
  /usr/local/sbin/provision-ssh-keys || provision_die "產生 SSH 金鑰失敗"
  # 22.10 起由 ssh.socket 接聽，第一次連線才啟動 ssh.service
  if systemctl is-enabled --quiet ssh.socket 2>/dev/null; then
    provision_service ssh.socket
    ! systemctl is-active --quiet ssh.service || systemctl reload ssh.service
  else
    provision_service ssh.service
    systemctl reload ssh.service
  fi
fi
provision_ok "已設定 SSH"
