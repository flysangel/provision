#!/usr/bin/env bash
# provision:summary 自我檢查：縮排不是兩個空格
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

for name in a b; do
      provision_ok "$name"
done
