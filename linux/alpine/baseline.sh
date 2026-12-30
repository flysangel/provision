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
for name in PROVISION_TIMEZONE PROVISION_NTP_SERVER PROVISION_DNS PROVISION_WAIT_TIMEOUT; do
  provision_value "$name" >/dev/null
done

# 不論成功或中途失敗，提醒都在整趟輸出的最後，而且只印一次
trap provision_password_reminder EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

run_bigred() {
  export PROVISION_PASSWORD_REMINDER=defer
  if $provision_password_given; then
    PROVISION_BIGRED_PASSWORD=$provision_password provision_run alpine/bigred.sh
  else
    provision_run alpine/bigred.sh
  fi
}

provision_run alpine/base.sh
run_bigred
provision_run alpine/swap-off.sh
provision_run alpine/network.sh
provision_run alpine/time.sh
provision_run alpine/boot-scripts.sh
provision_run alpine/ssh.sh
provision_run alpine/sudo.sh
provision_ok "已完成一鍵基準設定"
