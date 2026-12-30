#!/usr/bin/env bash
# provision:summary 安裝固定版本的 go-task（命令是 task）與 bash 補全
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/dev-tools.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/dev-tools.sh"

provision_require_root
provision_no_args "$@"

provision_dev_tool_install go-task

completion=/usr/local/share/bash-completion/completions/task
# 先取得完整內容再改動系統，task 失敗時既有的補全檔不變。使用暫時的 HOME，也不受目前目錄影響
home=$(mktemp -d)
status=0
content=$(cd / && HOME=$home /usr/local/bin/task --completion bash </dev/null) || status=$?
rm -rf "$home"
[[ $status == 0 ]] || provision_die "無法以 task 產生 bash 補全"
[[ -n $content ]] || provision_die "task 產生的 bash 補全是空的"

installed=0
if ! _provision_is_installed bash-completion; then
  provision_install bash-completion || exit 1
  installed=1
fi
provision_write_file "$completion" 644 <<<"$content"
cmp -s "$completion" <(printf '%s\n' "$content") || provision_die "$completion 的內容不符"
_provision_is_installed bash-completion || provision_die "bash-completion 沒有安裝成功"

if [[ $PROVISION_CHANGED == 1 || $installed == 1 ]]; then
  provision_ok "已設定 go-task 的 bash 補全"
else
  provision_skip "go-task 的 bash 補全已是預期內容"
fi
