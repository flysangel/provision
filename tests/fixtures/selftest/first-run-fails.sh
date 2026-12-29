#!/usr/bin/env bash
# provision:summary 自我檢查：第一次執行失敗，第二次成功
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

file=$PROVISION_SELFTEST_STATE/value

if [[ ! -f $file ]]; then
  echo 1 >"$file"
  provision_die "示範的失敗"
fi
provision_ok "已有內容"
