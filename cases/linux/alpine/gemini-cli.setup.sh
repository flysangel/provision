#!/usr/bin/env bash
set -euo pipefail

directory=/usr/local/lib/gemini-cli
table=$PROVISION_TEST_SET/lib/dev-tools.sh

# 假的舊安裝：目錄與連結
old_install() {
  mkdir -p "$directory" /usr/local/bin
  printf '%s\n' '#!/bin/sh' 'echo 0.0.1' >"$directory/gemini.js"
  chmod 755 "$directory/gemini.js"
  echo old >"$directory/old.txt"
  ln -s ../lib/gemini-cli/gemini.js /usr/local/bin/gemini
}

case $PROVISION_TEST_CASE in
replace)
  old_install
  ;;
bad-checksum)
  old_install
  # 另留一份供驗證腳本確認原目錄不變
  mkdir -p /var/tmp/provision-case
  cp -a "$directory" /var/tmp/provision-case/gemini-cli
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^(gemini-cli\|[^|]*\|)[0-9a-f]{64}\|/\1$wrong|/" "$table"
  grep -q "^gemini-cli|[^|]*|$wrong|" "$table"
  ;;
npm-global)
  apk --wait 600 add --no-cache nodejs npm
  home=$(mktemp -d)
  trap 'rm -rf "$home"' EXIT
  (cd / && HOME=$home npm install -g @google/gemini-cli@0.70.0 </dev/null)
  package=$(cd / && HOME=$home npm root -g)/@google/gemini-cli
  grep -Eq '"version"[[:space:]]*:[[:space:]]*"0\.70\.0"' "$package/package.json"
  [[ -L /usr/local/bin/gemini ]]
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
