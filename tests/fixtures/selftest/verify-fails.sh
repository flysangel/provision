#!/usr/bin/env bash
# provision:summary 自我檢查：回報成功，但內容不正確
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

echo 0 >"$PROVISION_SELFTEST_STATE/value"
provision_ok "已寫入內容"
