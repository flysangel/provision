#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
npmrc=/etc/npmrc
fake=/usr/local/bin/node
major=$(sed -n 's/^PROVISION_NODEJS_MAJOR=\([0-9][0-9]*\)$/\1/p' "$PROVISION_TEST_SET/lib/nodejs.sh")
[[ -n $major ]] || fail "讀不出期望的 Node.js 主版"

expect_no_success() {
  ! grep '^成功：' "$@" >&2 || fail "沒有改動，不應回報成功"
}

# expect_text <檔案> <整行的內容>
expect_text() {
  grep -qxF "$2" "$1" || fail "$1 沒有這一行：$2"
}

is_installed() {
  apk info -e "$1" >/dev/null 2>&1
}

if [[ $PROVISION_TEST_CASE == local-node ]]; then
  for file in "$out"/run-*.txt; do
    grep -q "^錯誤：.*$fake" "$file" || fail "$file 沒有說明 node 的位置"
  done
  expect_no_success "$out"/run-*.txt
  # 內容與 nodejs.setup.sh 放入的相同
  cmp "$fake" <(printf '%s\n' '#!/bin/sh' 'echo v0.0.1') >&2 || fail "原有的 $fake 被更動"
  [[ $(stat -c '%U %a' "$fake") == 'root 755' ]] || fail "原有的 $fake 的擁有者或權限被更動"
  for package in nodejs nodejs-current npm; do
    ! is_installed "$package" || fail "停止前安裝了 $package"
  done
  [[ ! -e $npmrc ]] || fail "停止前寫入了 $npmrc"
  echo "state: node=$(sha256sum <"$fake")"
  exit
fi

home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT

# 只留下全域的設定，也不在 root 的家目錄留下檔案
npm_clean() (
  cd "$home"
  env -i PATH="$PATH" HOME="$home" npm_config_update_notifier=false npm "$@"
)

for package in nodejs npm; do
  is_installed "$package" || fail "沒有安裝 $package"
done
node=$(/usr/bin/node --version) || fail "無法執行 /usr/bin/node"
[[ $node == "v$major".* ]] || fail "Node.js 是 $node，主版應為 $major"
node=${node#v}
npm=$(npm_clean --version) || fail "無法執行 npm"
[[ -n $npm ]] || fail "讀不出 npm 的版本"
echo "state: nodejs=$node"
echo "state: npm=$npm"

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
