#!/usr/bin/env bash
# provision:summary 自我檢查：載入前沒有取得函式檔
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_ok "沒有做任何事"
