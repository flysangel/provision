#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

tool=virtctl
file=/usr/local/bin/$tool
out=$PROVISION_TEST_OUTPUT

# 沒有備份，也沒有暫存檔
left=$(find /usr/local/bin -mindepth 1 \( -name '.provision*' -o -name "$tool?*" \))
[[ -z $left ]] || fail "留下了檔案：$left"

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  for log in "$out"/run-*.txt; do
    grep -q "^錯誤：$tool .*校驗碼不符" "$log" || fail "$log 沒有說明校驗碼不符"
  done
  cmp "$file" /var/tmp/provision-case-tool >&2 || fail "原有的 $tool 被更動"
  echo "state: $tool=unchanged"
  exit
fi

expected=$(sed -n "s/^$tool|\([^|]*\)|.*/\1/p" "$PROVISION_TEST_SET/lib/tools.sh")
[[ -n $expected ]] || fail "讀不到期望的版本"
[[ $(command -v "$tool") == "$file" ]] || fail "執行的不是 $file"
output=$(virtctl version --client 2>/dev/null) || fail "無法執行 $tool"
[[ $output =~ [0-9]+\.[0-9]+\.[0-9]+ ]] || fail "讀不出 $tool 的版本：$output"
actual=${BASH_REMATCH[0]}
[[ $actual == "$expected" ]] || fail "$tool 是 $actual，應為 $expected"
[[ $(stat -c '%U %a' "$file") == 'root 755' ]] || fail "$file 的擁有者或權限不符"
echo "state: $tool=$actual"
echo "state: sum=$(sha256sum <"$file")"

message="已安裝 $tool $expected"
[[ $PROVISION_TEST_CASE != replace ]] || message="$tool 已由 0.0.1 換成 $expected"
grep -qxF "成功：$message" "$out/run-1.txt" || fail "第一次執行沒有回報：$message"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：$tool 已是 $expected" "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi
