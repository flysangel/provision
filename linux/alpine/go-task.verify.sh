#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
target=/usr/local/bin/task
completion=/usr/local/share/bash-completion/completions/task
expected=$(sed -n 's/^go-task|\([^|]*\)|.*/\1/p' "$PROVISION_TEST_SET/lib/dev-tools.sh")
[[ -n $expected ]] || fail "讀不出期望的 go-task 版本"
pattern=${expected//./\\.}

is_installed() {
  if [[ -f /etc/alpine-release ]]; then
    apk info -e "$1" >/dev/null 2>&1
  else
    [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
  fi
}

# task 可能寫入家目錄，使用暫時的
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
run_task() {
  (cd / && HOME=$home "$target" "$@" </dev/null)
}

# 沒有備份，也沒有暫存檔
found=$(find /usr/local/bin -mindepth 1 -maxdepth 1 \( -name '.provision*' -o -name 'task?*' \))
[[ -z $found ]] || fail "留下備份或暫存檔：$found"

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  for log in "$out"/run-*.txt; do
    grep -q '^錯誤：go-task .*校驗碼不符' "$log" || fail "$log 沒有說明校驗碼不符"
    ! grep '^成功：' "$log" >&2 || fail "$log 回報了成功"
  done
  cmp "$target" /var/tmp/provision-case/binary >&2 || fail "原有的 $target 被更動"
  cmp "$completion" /var/tmp/provision-case/completion >&2 || fail "原有的 $completion 被更動"
  [[ $(stat -c '%U %a' "$target") == 'root 755' ]] || fail "$target 的擁有者或權限不符"
  echo "state: go-task=unchanged"
  exit
fi

[[ -f $target && ! -L $target ]] || fail "沒有 $target"
[[ $(stat -c '%U %a' "$target") == 'root 755' ]] || fail "$target 的擁有者或權限不符"
[[ $(command -v task) == "$target" ]] || fail "PATH 中的 task 不是 $target"
version=$(run_task --version) || fail "無法執行 $target"
[[ $version == "$expected" ]] || fail "task 是 $version，應為 $expected"

content=$(run_task --completion bash) || fail "無法以 task 產生 bash 補全"
[[ -n $content ]] || fail "task 產生的 bash 補全是空的"
cmp "$completion" <(printf '%s\n' "$content") >&2 || fail "$completion 不是 task 產生的補全"
is_installed bash-completion || fail "沒有安裝 bash-completion"

echo "state: go-task=$version"
echo "state: binary=$(sha256sum <"$target")"
echo "state: completion=$(sha256sum <"$completion")"

first=$out/run-1.txt
second=$out/run-2.txt
message="已安裝 go-task $expected"
[[ $PROVISION_TEST_CASE != replace ]] || message="go-task 已由 0.0.1 換成 $expected"
grep -qxF "成功：$message" "$first" || fail "第一次執行沒有回報：$message"
grep -q '^成功：已設定 go-task 的 bash 補全$' "$first" || fail "第一次執行沒有回報補全"
if [[ -e $second ]]; then
  grep -q "^略過：go-task 已是 $pattern\$" "$second" || fail "重跑時沒有標明略過"
  grep -q '^略過：go-task 的 bash 補全已是預期內容$' "$second" || fail "重跑時沒有標明略過補全"
  ! grep '^成功：' "$second" >&2 || fail "沒有改動，不應回報成功"
fi

# 42 由 shell 計算，輸入的命令回顯時不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  for mark in version-42 completion-42; do
    grep -q "$mark" "$login" || {
      cat "$login" >&2
      fail "一般使用者的登入沒有通過檢查：$mark"
    }
  done
  grep -q "$pattern" "$login" || fail "一般使用者看到的 task 版本不是 $expected"
fi
