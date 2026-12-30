#!/usr/bin/env bash
set -euo pipefail

root=/usr/local/go
table=$PROVISION_TEST_SET/lib/dev-tools.sh

# 假的舊版本，多放一個新版沒有的檔案；另留一份供驗證腳本確認原目錄不變
mkdir -p "$root/bin"
printf '#!/bin/sh\necho go version go1.0.1 linux/amd64\n' >"$root/bin/go"
chmod 755 "$root/bin/go"
echo go1.0.1 >"$root/VERSION"
echo old >"$root/old.txt"
mkdir -p /var/tmp/provision-case
cp -a "$root" /var/tmp/provision-case/go

case $PROVISION_TEST_CASE in
replace)
  # 內容不同的既有 PATH 設定，應被覆寫
  echo '# old content' >/etc/profile.d/provision-go.sh
  chmod 644 /etc/profile.d/provision-go.sh
  ;;
bad-checksum)
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^(go\|[^|]*\|)[0-9a-f]{64}\|/\1$wrong|/" "$table"
  grep -q "^go|[^|]*|$wrong|" "$table"
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
