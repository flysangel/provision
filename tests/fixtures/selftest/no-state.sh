#!/usr/bin/env bash
# provision:summary 自我檢查：驗證腳本沒有輸出 state 行
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

echo 1 >"$PROVISION_SELFTEST_STATE/value"
provision_ok "已寫入內容"
