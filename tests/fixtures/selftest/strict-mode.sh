#!/usr/bin/env bash
# provision:summary 自我檢查：沒有設定 pipefail
# provision:environments container
set -eu
. "$(dirname "$0")/../lib/common.sh"

provision_ok "沒有做任何事"
