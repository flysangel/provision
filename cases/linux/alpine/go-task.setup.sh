#!/usr/bin/env bash
set -euo pipefail

target=/usr/local/bin/task
completion=/usr/local/share/bash-completion/completions/task
table=$PROVISION_TEST_SET/lib/dev-tools.sh
saved=/var/tmp/provision-case

case $PROVISION_TEST_CASE in
replace | bad-checksum) ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac

# 假的舊版本與舊的補全；另留一份供驗證腳本確認原檔不變
mkdir -p "${target%/*}" "${completion%/*}" "$saved"
printf '#!/bin/sh\necho 0.0.1\n' >"$target"
chmod 755 "$target"
printf '# 舊的 go-task 補全\n' >"$completion"
chmod 644 "$completion"
cp "$target" "$saved/binary"
cp "$completion" "$saved/completion"

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^(go-task\|[^|]*\|)[0-9a-f]{64}\|/\1$wrong|/" "$table"
  grep -q "^go-task|[^|]*|$wrong|" "$table"
fi
