#!/usr/bin/env bash
# provision:summary 自我檢查：案例檔有不認得的欄位
# provision:environments container
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

provision_ok "沒有做任何事"
