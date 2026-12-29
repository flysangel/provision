#!/usr/bin/env bash
# provision:summary 自我檢查：正確的腳本
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

file=$PROVISION_SELFTEST_STATE/value

if [[ -f $file ]]; then
  provision_skip "已有內容"
  exit 0
fi
echo 1 >"$file"
provision_ok "已寫入內容"
