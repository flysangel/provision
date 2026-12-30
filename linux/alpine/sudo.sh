#!/usr/bin/env bash
# provision:summary 鎖定 root 密碼，管理群組使用 sudo 不需密碼
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/account.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/account.sh"

provision_require_root
provision_no_args "$@"

group=wheel
changed=false

# 管理群組中 root 以外、登入 shell 有效的成員，每行一個；主要群組是它的帳號也算
admin_accounts() {
  local entry gid members user uid primary shell
  entry=$(getent group "$group") || return 0
  IFS=: read -r _ _ gid members <<<"$entry"
  while IFS=: read -r user _ uid primary _ _ shell; do
    [[ $uid != 0 ]] || continue
    [[ $primary == "$gid" || ,$members, == *",$user,"* ]] || continue
    shell=${shell:-/bin/sh}
    [[ -x $shell && ${shell##*/} != nologin && ${shell##*/} != false ]] || continue
    printf '%s\n' "$user"
  done < <(getent passwd)
}

root_is_locked() {
  local entry password
  entry=$(grep '^root:' /etc/shadow) || return 1
  password=${entry#*:}
  password=${password%%:*}
  [[ $password == '!'* || $password == '*'* ]]
}

mapfile -t admins < <(admin_accounts)
((${#admins[@]} > 0)) || provision_die "$group 群組沒有 root 以外可登入的帳號，不鎖定 root"

provision_install sudo
provision_sudoers 20-provision-nopasswd <<<"%$group ALL=(ALL:ALL) NOPASSWD: ALL"
((PROVISION_CHANGED == 0)) || changed=true

# 後面的規則會蓋過這一條，所以實際執行；先清除快取，才不會把剛輸入過密碼當成免密碼
usable=()
for user in "${admins[@]}"; do
  if (cd / && su -s /bin/sh "$user" -c 'sudo -k && sudo -n true') </dev/null >/dev/null 2>&1; then
    usable+=("$user")
  else
    echo "說明：$user 不能免密碼使用 sudo"
  fi
done
((${#usable[@]} > 0)) || provision_die "$group 群組沒有帳號能免密碼使用 sudo，不鎖定 root"

# 已鎖定時再執行 passwd -l，Alpine 會以 1 結束
if ! root_is_locked; then
  passwd -l root >/dev/null || provision_die "無法鎖定 root"
  root_is_locked || provision_die "root 沒有鎖定"
  changed=true
fi

if $changed; then
  provision_ok "已鎖定 root；可免密碼使用 sudo 的帳號：${usable[*]}"
else
  provision_skip "root 已鎖定，$group 群組已可免密碼使用 sudo"
fi
