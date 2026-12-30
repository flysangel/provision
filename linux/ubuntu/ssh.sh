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

changed=false

start_service() {
  if ! systemctl is-enabled --quiet "$1" || ! systemctl is-active --quiet "$1"; then
    changed=true
  fi
  provision_service "$1"
}

for package in openssh-server openssh-client; do
  _provision_is_installed "$package" || changed=true
done
provision_install openssh-server openssh-client
provision_ssh_config
provision_ssh_install_keys_program
provision_ssh_check

if [[ $(provision_environment) == none ]]; then
  provision_skip "沒有服務管理程式，不產生 SSH 金鑰；容器第一次啟動時請執行 /usr/local/sbin/provision-ssh-keys"
  provision_skip "沒有服務管理程式，不啟動 sshd"
else
  keys=$(provision_ssh_keys_state)
  /usr/local/sbin/provision-ssh-keys || provision_die "產生 SSH 金鑰失敗"
  [[ $(provision_ssh_keys_state) == "$keys" ]] || changed=true
  # 沒有改動時也重新載入：前一次可能寫好設定後就中斷。
  # 22.10 起由 ssh.socket 接聽，第一次連線才啟動 ssh.service
  if systemctl is-enabled --quiet ssh.socket 2>/dev/null; then
    start_service ssh.socket
    ! systemctl is-active --quiet ssh.service || systemctl reload ssh.service
  else
    start_service ssh.service
    systemctl reload ssh.service
  fi
fi

if $changed || [[ $PROVISION_SSH_CHANGED == 1 ]]; then
  provision_ok "已設定 SSH"
else
  provision_skip "SSH 已是預期的狀態"
fi
