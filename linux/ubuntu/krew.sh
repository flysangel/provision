#!/usr/bin/env bash
# provision:summary 為 root 與每個 /home 使用者安裝 krew，並設定執行路徑
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/tools.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/tools.sh"

provision_require_root
provision_no_args "$@"

provision_run ubuntu/kubectl.sh

changed=0
# krew 以 git 取得外掛的索引
_provision_is_installed git || changed=1
provision_install git

# 登入的 ash、dash 與 Bash 都會讀取，所以只用 POSIX 寫法。放在 PATH 的後面，家目錄的檔案不會蓋過系統的命令
provision_write_file /etc/profile.d/provision-krew.sh 644 <<'EOF'
if [ -n "${HOME:-}" ]; then
  case ":$PATH:" in
  *":$HOME/.krew/bin:"*) ;;
  *)
    PATH="$PATH:$HOME/.krew/bin"
    export PATH
    ;;
  esac
fi
EOF
[[ $PROVISION_CHANGED == 0 ]] || changed=1
if [[ $changed == 1 ]]; then
  provision_ok "已安裝 git 並設定 krew 的執行路徑"
else
  provision_skip "git 與 krew 的執行路徑已是預期的狀態"
fi

# 對象與 provision-ssh-keys 相同：家目錄在 /home 下且存在的使用者
users=(root)
while IFS=: read -r user _ _ _ _ home _; do
  if [[ $home == /home/?* && -d $home ]]; then
    users+=("$user")
  fi
done < <(getent passwd)
for user in "${users[@]}"; do
  provision_krew_install "$user"
done
