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

# npm_package <前置目錄>：手工做出 npm 全域安裝的結果，不必先安裝 Node.js
npm_package() {
  local package=$1/lib/node_modules/@google/gemini-cli
  mkdir -p "$package/bundle" "$1/bin"
  printf '%s\n' '{"name":"@google/gemini-cli","version":"0.70.0","bin":{"gemini":"bundle/gemini.js"}}' \
    >"$package/package.json"
  printf '%s\n' '#!/usr/bin/env node' 'console.log("0.70.0")' >"$package/bundle/gemini.js"
  chmod 755 "$package/bundle/gemini.js"
  ln -s ../lib/node_modules/@google/gemini-cli/bundle/gemini.js "$1/bin/gemini"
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
  # Ubuntu 自己的 npm 放在 /usr/local，NodeSource 的 npm 放在 /usr
  npm_package /usr/local
  npm_package /usr
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
