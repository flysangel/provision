#!/usr/bin/env bash
# provision:summary 自我檢查：沒有使用帶入的值，只有第二個案例會發現
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

echo 1 >"$PROVISION_SELFTEST_STATE/value"
provision_ok "已寫入內容"
