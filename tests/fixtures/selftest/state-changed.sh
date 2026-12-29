#!/usr/bin/env bash
# provision:summary 自我檢查：每次執行都多寫一個字
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

printf x >>"$PROVISION_SELFTEST_STATE/value"
provision_ok "已寫入內容"
