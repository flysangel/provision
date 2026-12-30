#!/usr/bin/env bash
# provision:summary 一鍵基準設定：把主機一次設定到可用的狀態
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/account.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/account.sh"

provision_require_root
provision_no_args "$@"

# 先檢查全部帶入的值，才不會做到一半才停止；密碼取出後就從環境移除，只傳給 bigred.sh
provision_password=
provision_password_given=false
provision_take_password
for name in PROVISION_TIMEZONE PROVISION_NTP_SERVER PROVISION_APT_MIRROR PROVISION_WAIT_TIMEOUT; do
  provision_value "$name" >/dev/null
done
provision_refuse_in_cloud_init

# 不論成功或中途失敗，提醒都在整趟輸出的最後，而且只印一次
trap provision_password_reminder EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

run_bigred() {
  export PROVISION_PASSWORD_REMINDER=defer
  if $provision_password_given; then
    PROVISION_BIGRED_PASSWORD=$provision_password provision_run ubuntu/bigred.sh
  else
    provision_run ubuntu/bigred.sh
  fi
}

# cloud-init 進行中可能改寫後面的設定，所以最先移除；套用 netplan 可能中斷連線，所以在最後
provision_run ubuntu/cloud-init-remove.sh
provision_run ubuntu/apt.sh
provision_run ubuntu/base.sh
run_bigred
provision_run ubuntu/swap-off.sh
provision_run ubuntu/network.sh
provision_run ubuntu/time.sh
provision_run ubuntu/boot-scripts.sh
provision_run ubuntu/locale.sh
provision_run ubuntu/ssh.sh
provision_run ubuntu/sudo.sh
provision_run ubuntu/netplan.sh
provision_ok "已完成一鍵基準設定"
