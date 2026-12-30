#!/usr/bin/env bash
# provision:summary 自我檢查：每個案例都正確的腳本
# provision:environments container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

file=$PROVISION_SELFTEST_STATE/value
value=${PROVISION_DEMO_VALUE-1}

[[ -n $value ]] || provision_die "值不得為空"
if [[ -f $file ]]; then
  provision_skip "已有內容"
  exit 0
fi
printf '%s\n' "$value" >"$file"
provision_ok "已寫入內容"
