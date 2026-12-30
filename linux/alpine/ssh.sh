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
_provision_is_installed openssh || changed=true
provision_install openssh

# 沒有 PAM 的 sshd 會拒絕密碼欄以 ! 開頭的帳號；改為 * 後仍不能用密碼登入，但可用金鑰
while IFS=: read -r user _ _ _ _ home _; do
  [[ $home == /home/?* ]] || continue
  hash=$(grep "^$user:" /etc/shadow | cut -d: -f2) || continue
  if [[ $hash == !* ]]; then
    chpasswd -e <<<"$user:*${hash#!}" 2>/dev/null
    changed=true
  fi
done < <(getent passwd)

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
  if [[ ! -L /etc/runlevels/default/sshd && ! -L /etc/runlevels/boot/sshd ]] ||
    ! rc-service --quiet sshd status >/dev/null 2>&1; then
    changed=true
  fi
  provision_service sshd
  # 沒有改動時也重新載入：前一次可能寫好設定後就中斷
  rc-service sshd reload
fi

if $changed || [[ $PROVISION_SSH_CHANGED == 1 ]]; then
  provision_ok "已設定 SSH"
else
  provision_skip "SSH 已是預期的狀態"
fi
