#!/usr/bin/env bash
# provision:summary 建立可使用 sudo 的 bigred 使用者，設定密碼與更改密碼的提醒
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/account.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/account.sh"

provision_require_root
provision_no_args "$@"

uid=1001
group=wheel
provision_password_given=false
created=false
changed=false
provision_take_password

if ! getent passwd bigred >/dev/null; then
  owner=$(getent passwd "$uid" | cut -d: -f1) || true
  [[ -z $owner ]] || provision_die "UID $uid 已被 $owner 使用，無法建立 bigred"
fi

provision_install sudo

if ! getent passwd bigred >/dev/null; then
  if getent group bigred >/dev/null; then
    adduser -D -s /bin/bash -u "$uid" -G bigred bigred
  else
    adduser -D -s /bin/bash -u "$uid" bigred
  fi
  created=true
  changed=true
  $provision_password_given || provision_password=$PROVISION_DEFAULT_PASSWORD
elif [[ $(id -u bigred) != "$uid" ]]; then
  echo "說明：bigred 已存在，保留原本的 UID $(id -u bigred)"
fi

# 沒有帶入時不更動既有的密碼；與目前相同時不重設，雜湊才不會改變
if $created || $provision_password_given; then
  if ! provision_password_matches <<<"$provision_password"; then
    if ! chpasswd <<<"bigred:$provision_password" >/dev/null || ! provision_password_matches <<<"$provision_password"; then
      # 留下沒有密碼的帳號時，重跑會當成既有帳號而不設定密碼
      ! $created || deluser --remove-home bigred
      provision_die "無法設定 bigred 的密碼"
    fi
    changed=true
  fi
fi

if [[ " $(id -nG bigred) " != *" $group "* ]]; then
  addgroup bigred "$group"
  changed=true
fi
provision_sudoers 10-provision-admin <<<"%$group ALL=(ALL:ALL) ALL"
((PROVISION_CHANGED == 0)) || changed=true
provision_install_password_reminder
((PROVISION_CHANGED == 0)) || changed=true

[[ " $(id -nG bigred) " == *" $group "* ]] || provision_die "bigred 不屬於 $group 群組"
if $changed; then
  provision_ok "已設定 bigred（UID $(id -u bigred)）"
else
  provision_skip "bigred 已是預期的狀態"
fi

# 由 baseline.sh 串接時，改由它在整趟的最後提醒
if [[ ${PROVISION_PASSWORD_REMINDER:-} != defer ]]; then
  provision_password_reminder
fi
