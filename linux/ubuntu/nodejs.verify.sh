#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
library=$PROVISION_TEST_SET/lib/nodejs.sh
npmrc=/usr/etc/npmrc
fake=/usr/local/bin/node
key=/etc/apt/keyrings/provision-nodesource.asc
list=/etc/apt/sources.list.d/provision-nodesource.list
major=$(sed -n 's/^PROVISION_NODEJS_MAJOR=\([0-9][0-9]*\)$/\1/p' "$library")
[[ -n $major ]] || fail "讀不出期望的 Node.js 主版"
fingerprint=$(sed -n 's/.* expected=\([0-9A-F]\{40\}\) .*/\1/p' "$library")
[[ $fingerprint =~ ^[0-9A-F]{40}$ ]] || fail "讀不出期望的金鑰指紋"

expect_no_success() {
  ! grep '^成功：' "$@" >&2 || fail "沒有改動，不應回報成功"
}

# expect_text <檔案> <整行的內容>
expect_text() {
  grep -qxF "$2" "$1" || fail "$1 沒有這一行：$2"
}

is_installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

# 停止時沒有放入套件、來源、金鑰與設定
expect_untouched() {
  local package file
  expect_no_success "$out"/run-*.txt
  for package in nodejs npm; do
    ! is_installed "$package" || fail "停止前安裝了 $package"
  done
  for file in "$list" "$key" "$npmrc"; do
    [[ ! -e $file ]] || fail "停止前寫入了 $file"
  done
  ! grep -rs 'deb\.nodesource\.com' /etc/apt >&2 || fail "停止前加入了 NodeSource 套件來源"
}

case $PROVISION_TEST_CASE in
local-node)
  for file in "$out"/run-*.txt; do
    grep -q "^錯誤：.*$fake" "$file" || fail "$file 沒有說明 node 的位置"
  done
  expect_untouched
  # 內容與 nodejs.setup.sh 放入的相同
  cmp "$fake" <(printf '%s\n' '#!/bin/sh' 'echo v0.0.1') >&2 || fail "原有的 $fake 被更動"
  [[ $(stat -c '%U %a' "$fake") == 'root 755' ]] || fail "原有的 $fake 的擁有者或權限被更動"
  echo "state: node=$(sha256sum <"$fake")"
  exit
  ;;
bad-fingerprint)
  # 前置腳本已把函式檔內預期的指紋改掉
  for file in "$out"/run-*.txt; do
    actual=$(sed -n "s/^錯誤：.*NodeSource.*預期 $fingerprint，實際 \([0-9A-F]\{40\}\)\$/\1/p" "$file")
    [[ -n $actual && $actual != "$fingerprint" ]] || fail "$file 沒有說明預期與實際的指紋"
  done
  expect_untouched
  [[ ! -e /usr/bin/node ]] || fail "停止前放入了 /usr/bin/node"
  echo "state: nodejs=none"
  exit
  ;;
esac

home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT

# 只留下全域的設定，也不在 root 的家目錄留下檔案
npm_clean() (
  cd "$home"
  env -i PATH="$PATH" HOME="$home" npm_config_update_notifier=false npm "$@"
)

is_installed nodejs || fail "沒有安裝 nodejs"
# 上游的套件已含這兩個套件的內容
for package in npm libnode-dev; do
  ! is_installed "$package" || fail "Ubuntu 的 $package 沒有移除"
done
audit=$(dpkg --audit) || fail "無法檢查套件狀態"
[[ -z $audit ]] || fail "套件狀態不一致：$audit"
node=$(/usr/bin/node --version) || fail "無法執行 /usr/bin/node"
[[ $node == "v$major".* ]] || fail "Node.js 是 $node，主版應為 $major"
node=${node#v}
npm=$(npm_clean --version) || fail "無法執行 npm"
[[ -n $npm ]] || fail "讀不出 npm 的版本"
echo "state: nodejs=$(dpkg-query -W -f '${Version}' nodejs)"
echo "state: npm=$npm"

source="deb [signed-by=$key] https://deb.nodesource.com/node_$major.x nodistro main"
[[ $(<"$list") == "$source" ]] || fail "$list 的內容不符"
for file in "$list" "$key"; do
  [[ $(stat -c '%U %a' "$file") == 'root 644' ]] || fail "$file 的擁有者或權限不符"
done
listed=$(gpg --homedir "$home" --batch --show-keys --with-colons "$key" 2>/dev/null) || fail "讀不出 $key"
# 主金鑰的指紋是 pub 之後的第一個 fpr
actual=$(awk -F: '
  $1 == "pub" { primary = 1; next }
  $1 == "fpr" && primary { print $10; primary = 0 }
' <<<"$listed")
[[ $actual == "$fingerprint" ]] || fail "金鑰的指紋是 $actual，應為 $fingerprint"
echo "state: source=$(sha256sum <"$list")"
echo "state: key=$(sha256sum <"$key")"

config=$(npm_clean config get --location=global fund audit) || fail "讀不出 npm 的全域設定"
[[ $config == $'fund=false\naudit=false' ]] || fail "npm 的全域設定不符：$config"
[[ $(stat -c '%U %a' "$npmrc") == 'root 644' ]] || fail "$npmrc 的擁有者或權限不符"
echo "state: npmrc=$(sha256sum <"$npmrc")"

first=$out/run-1.txt
second=$out/run-2.txt
if [[ $PROVISION_TEST_CASE == other-major ]]; then
  old=$(</var/lib/provision-case/nodejs)
  expect_text "$first" "成功：Node.js 已由 ${old#v} 換成 $node（npm $npm）"
else
  expect_text "$first" "成功：已安裝 Node.js $node 與 npm $npm"
fi
expect_text "$first" "成功：已關閉 npm 的 fund 與 audit 訊息"
if [[ -e $second ]]; then
  expect_text "$second" "略過：Node.js 已是 $node（npm $npm）"
  expect_text "$second" "略過：npm 的 fund 與 audit 訊息已關閉"
  expect_no_success "$second"
fi

# 42 由 node 計算，true 來自安裝的套件；輸入的命令回顯時都不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  if ! grep -q 'node-42-true' "$login" || ! grep -q 'npm-out:.*added' "$login"; then
    cat "$login" >&2
    fail "登入的一般使用者不能以 npm 安裝套件並執行"
  fi
  ! grep -E 'looking for funding|npm fund|npm audit|audited|vulnerabilit' "$login" >&2 ||
    fail "npm 仍有 fund 或 audit 訊息"
fi
