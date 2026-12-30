#!/usr/bin/env bash
# provision:summary 安裝固定版本的 Gemini CLI，缺少 Node.js 時一併安裝
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/dev-tools.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/dev-tools.sh"

provision_require_root
provision_no_args "$@"

provision_run ubuntu/nodejs.sh

# 解開壓縮檔用；Alpine 的 BusyBox 已有
provision_install unzip

provision_dev_tool_install gemini-cli
