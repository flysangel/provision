#!/usr/bin/env bash
# provision:summary 自我檢查：if 沒有結尾
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

if true; then
  provision_ok "沒有做任何事"
