#!/usr/bin/env bash
# provision:summary 自我檢查：第二次執行失敗
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

file=$PROVISION_SELFTEST_STATE/value

[[ ! -f $file ]] || provision_die "示範的失敗"
echo 1 >"$file"
provision_ok "已寫入內容"
