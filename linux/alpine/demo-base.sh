#!/usr/bin/env bash
# provision:summary 示範：寫入一個檔案
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"

provision_require_root

file=/var/lib/provision-demo/base.txt
content='provision demo-base'

if [[ -f $file && $(<"$file") == "$content" ]]; then
  provision_skip "$file 已是預期內容"
  exit 0
fi

mkdir -p "${file%/*}"
printf '%s\n' "$content" >"$file"

[[ $(<"$file") == "$content" ]] || provision_die "$file 的內容不符"
provision_ok "已寫入 $file"
