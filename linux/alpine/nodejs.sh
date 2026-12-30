#!/usr/bin/env bash
# provision:summary 安裝 Node.js 與 npm，並關閉 npm 的 fund 與 audit 訊息
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/nodejs.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/nodejs.sh"

provision_require_root
provision_no_args "$@"
timeout=$(provision_value PROVISION_WAIT_TIMEOUT)
action=$(provision_nodejs_action)

install_nodejs() {
  # nodejs-current 不能與 nodejs 同時安裝
  if _provision_is_installed nodejs-current; then
    apk --wait "$timeout" del nodejs-current || provision_die "移除 nodejs-current 失敗"
  fi
  apk --wait "$timeout" add --no-cache -u "nodejs~$PROVISION_NODEJS_MAJOR" npm ||
    provision_die "安裝 Node.js $PROVISION_NODEJS_MAJOR 失敗"
}

# 使用暫時的家目錄，不在 root 的家目錄留下檔案
npm_version() {
  local home version
  home=$(mktemp -d)
  version=$(_provision_nodejs_npm "$home" --version) || version=
  rm -rf "$home"
  [[ -n $version ]] || return 1
  printf '%s\n' "$version"
}

if [[ $action != skip ]]; then
  if [[ $action == npm ]]; then
    # 主版已符合，不更動 nodejs 或 nodejs-current
    provision_install npm
  else
    install_nodejs
  fi
  hash -r
  current=$(provision_nodejs_action)
  [[ $current == skip ]] || provision_die "安裝後的 Node.js 或 npm 不是預期的狀態（$current）"
fi

node=$(env -u NODE_OPTIONS node --version) || provision_die "無法執行 node"
node=${node#v}
npm=$(npm_version) || provision_die "無法執行 npm"
provision_nodejs_npm_config

case $action in
skip) provision_skip "Node.js 已是 $node（npm $npm）" ;;
install) provision_ok "已安裝 Node.js $node 與 npm $npm" ;;
npm) provision_ok "已補上 npm $npm（Node.js $node）" ;;
replace*) provision_ok "Node.js 已由 ${action#replace } 換成 $node（npm $npm）" ;;
esac
if [[ $PROVISION_CHANGED == 1 ]]; then
  provision_ok "已關閉 npm 的 fund 與 audit 訊息"
else
  provision_skip "npm 的 fund 與 audit 訊息已關閉"
fi
