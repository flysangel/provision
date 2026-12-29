#!/usr/bin/env bash
# provision:summary 自我檢查：執行時間超過時限
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

sleep 30
provision_ok "等待結束"
