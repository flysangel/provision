#!/usr/bin/env bash
set -euo pipefail

tool=kube-linter
table=$PROVISION_TEST_SET/lib/tools.sh

# 假的舊版本；另留一份供驗證腳本確認原檔不變
mkdir -p /usr/local/bin
printf '#!/bin/sh\necho v0.0.1\n' >"/usr/local/bin/$tool"
chmod 755 "/usr/local/bin/$tool"
cp "/usr/local/bin/$tool" /var/tmp/provision-case-tool

case $PROVISION_TEST_CASE in
replace) ;;
bad-checksum)
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^($tool\|[^|]*\|)[0-9a-f]{64}\|/\1$wrong|/" "$table"
  grep -q "^$tool|[^|]*|$wrong|" "$table"
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
