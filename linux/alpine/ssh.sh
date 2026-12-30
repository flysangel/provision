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

provision_install openssh

# 沒有 PAM 的 sshd 會拒絕密碼欄以 ! 開頭的帳號；改為 * 後仍不能用密碼登入，但可用金鑰
while IFS=: read -r user _ _ _ _ home _; do
  [[ $home == /home/?* ]] || continue
  hash=$(grep "^$user:" /etc/shadow | cut -d: -f2) || continue
  if [[ $hash == !* ]]; then
    chpasswd -e <<<"$user:*${hash#!}" 2>/dev/null
  fi
done < <(getent passwd)

provision_ssh_config
provision_ssh_install_keys_program
provision_ssh_check

if [[ $(provision_environment) == none ]]; then
  provision_skip "沒有服務管理程式，不產生 SSH 金鑰；容器第一次啟動時請執行 /usr/local/sbin/provision-ssh-keys"
  provision_skip "沒有服務管理程式，不啟動 sshd"
else
  /usr/local/sbin/provision-ssh-keys || provision_die "產生 SSH 金鑰失敗"
  provision_service sshd
  rc-service sshd reload
fi
provision_ok "已設定 SSH"
