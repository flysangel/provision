#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
target=/usr/local/bin/kubectl
completion=/usr/local/share/bash-completion/completions/kubectl
expected=$(sed -n 's/^kubectl|\([^|]*\)|.*/\1/p' "$PROVISION_TEST_SET/lib/tools.sh")
[[ -n $expected ]] || fail "讀不出期望的 kubectl 版本"
pattern=${expected//./\\.}

# 每次執行的輸出都有符合的行
expect_line() {
  local file
  for file in "$out"/run-*.txt; do
    grep -q "$1" "$file" || fail "$file 沒有符合的輸出：$1"
  done
}

expect_no_success() {
  ! grep '^成功：' "$@" >&2 || fail "沒有改動，不應回報成功"
}

# 沒有備份，也沒有暫存檔
expect_no_leftover() {
  local found
  found=$(find /usr/local/bin -mindepth 1 -maxdepth 1 \( -name '.provision*' -o -name '*kubectl*' \) ! -name kubectl)
  [[ -z $found ]] || fail "留下備份或暫存檔：$found"
}

# 印出 v 開頭的版本
client_version() {
  "$1" version --client | sed -n 's/^Client Version: *//p'
}

is_installed() {
  if [[ -f /etc/alpine-release ]]; then
    apk info -e "$1" >/dev/null 2>&1
  else
    [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
  fi
}

# 寫法與 kubectl.setup.sh 相同
package_version() {
  if [[ -f /etc/alpine-release ]]; then
    apk info -v 2>/dev/null | grep '^kubectl-[0-9]'
  else
    dpkg-query -W -f '${Version}\n' kubectl
  fi
}

case $PROVISION_TEST_CASE in
bad-checksum)
  expect_line '^錯誤：.*校驗碼不符'
  expect_no_success "$out"/run-*.txt
  # 內容與 kubectl.setup.sh 放入的相同
  cmp "$target" <(printf '%s\n' '#!/bin/sh' "echo 'Client Version: v0.0.1'") >&2 || fail "原有的 $target 被更動"
  [[ $(stat -c '%U %a' "$target") == 'root 755' ]] || fail "原有的 $target 的擁有者或權限被更動"
  expect_no_leftover
  [[ ! -e $completion ]] || fail "停止前寫入了 $completion"
  echo "state: kubectl=$(sha256sum <"$target")"
  exit
  ;;
node)
  packaged=$(client_version /usr/bin/kubectl) || fail "無法執行 /usr/bin/kubectl"
  [[ -n $packaged ]] || fail "讀不出 /usr/bin/kubectl 的版本"
  expect_line "^略過：.*${packaged//./\\.}"
  expect_no_success "$out"/run-*.txt
  [[ ! -e $target && ! -L $target ]] || fail "已是節點，不應有 $target"
  [[ ! -e $completion ]] || fail "已是節點，不應寫入 $completion"
  expect_no_leftover
  package=$(package_version) || fail "沒有 kubectl 套件"
  [[ $package == "$(</var/lib/provision-case/kubectl)" ]] || fail "kubectl 套件的版本被更動：$package"
  echo "state: package=$package"
  echo "state: kubectl=$packaged"
  exit
  ;;
esac

[[ -f $target && ! -L $target ]] || fail "沒有 $target"
[[ $(stat -c '%U %a' "$target") == 'root 755' ]] || fail "$target 的擁有者或權限不符"
version=$(client_version "$target") || fail "無法執行 $target"
[[ $version == "v$expected" ]] || fail "kubectl 是 $version，應為 v$expected"
expect_no_leftover
echo "state: kubectl=$version"

grep -q __start_kubectl "$completion" || fail "$completion 不是 kubectl 的補全"
is_installed bash-completion || fail "沒有安裝 bash-completion"
echo "state: completion=$(sha256sum <"$completion")"

first=$out/run-1.txt
second=$out/run-2.txt
if [[ $PROVISION_TEST_CASE == replace ]]; then
  grep -q "^成功：kubectl 已由 0\.0\.1 換成 $pattern\$" "$first" || fail "沒有說明原本與新的版本"
else
  grep -q "^成功：已安裝 kubectl $pattern\$" "$first" || fail "第一次執行沒有回報成功"
fi
grep -q '^成功：已設定 kubectl 的 bash 補全' "$first" || fail "第一次執行沒有回報補全"
if [[ -e $second ]]; then
  grep -q "^略過：kubectl 已是 $pattern\$" "$second" || fail "重跑時沒有標明略過"
  grep -q '^略過：kubectl 的 bash 補全' "$second" || fail "重跑時沒有標明略過補全"
  expect_no_success "$second"
fi

# 42 由 shell 計算，輸入的命令回顯時不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  grep -q 'completion-42' "$login" || {
    cat "$login" >&2
    fail "登入的 bash 沒有 kubectl 的補全"
  }
fi
