#!/usr/bin/env bash
# provision:summary 安裝固定版本的 Go，並讓所有使用者登入後都能使用
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/dev-tools.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/dev-tools.sh"

provision_require_root
provision_no_args "$@"

provision_dev_tool_install go

# 略過工具時仍補齊 PATH 設定。/etc/profile 由 sh 與 Bash 載入，所以只用 POSIX 的寫法
profile=/etc/profile.d/provision-go.sh
provision_write_file "$profile" 644 <<'EOF'
# 由 provision 的 go.sh 寫入，重新執行時會覆寫
case ":${PATH:-}:" in
*:/usr/local/go/bin:*) ;;
*) PATH=/usr/local/go/bin${PATH:+:$PATH} ;;
esac
if [ -n "${HOME:-}" ]; then
  case ":$PATH:" in
  *":$HOME/go/bin:"*) ;;
  *) PATH=$PATH:$HOME/go/bin ;;
  esac
fi
export PATH
EOF

# 以乾淨的 PATH 讀回實際生效的結果
found=$(env -i PATH=/usr/bin:/bin sh -c ". $profile; command -v go") || found=
[[ $found == /usr/local/go/bin/go ]] || provision_die "載入 $profile 後找到的 go 是 ${found:-沒有}"

if [[ $PROVISION_CHANGED == 1 ]]; then
  provision_ok "已寫入 Go 的 PATH 設定，重新登入後生效"
else
  provision_skip "Go 的 PATH 設定已是預期內容"
fi
