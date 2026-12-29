#!/usr/bin/env bash
# provision:summary 自我檢查：供映像建置使用但沒有宣告 container
# provision:environments vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

provision_ok "沒有做任何事"
