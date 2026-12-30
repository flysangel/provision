#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

case=$PROVISION_TEST_CASE
out=$PROVISION_TEST_OUTPUT
rules=/etc/sudoers.d/20-provision-nopasswd
group=sudo
[[ ! -f /etc/alpine-release ]] || group=wheel
original=$(</var/lib/provision-case/root)
hash=$(grep '^root:' /etc/shadow | cut -d: -f2)

if [[ $case == no-admin ]]; then
  [[ $hash != '!'* && $hash != '*'* ]] || fail "沒有其他帳號時仍鎖定了 root"
  [[ $(sha256sum <<<"$hash") == "$original" ]] || fail "root 的密碼被更動"
  [[ ! -e $rules ]] || fail "停止前寫入了 $rules"
  [[ $(command -v sudo || true) == "$(</var/lib/provision-case/sudo)" ]] || fail "停止前安裝了 sudo"
  for file in "$out"/run-*.txt; do
    grep -q "^錯誤：$group 群組沒有 root 以外可登入的帳號" "$file" || fail "$file 沒有說明原因"
  done
  echo "state: root=$original"
  exit
fi

[[ $hash == '!'* ]] || fail "root 沒有鎖定"
[[ $(sha256sum <<<"${hash#!}") == "$original" ]] || fail "鎖定時改變了 root 原本的雜湊"

[[ $(stat -c '%U %a' "$rules") == 'root 440' ]] || fail "$rules 的擁有者或權限不符"
[[ $(<"$rules") == "%$group ALL=(ALL:ALL) NOPASSWD: ALL" ]] || fail "$rules 的內容不符"
visudo -c >/dev/null || fail "sudoers 的語法有誤"

cd /
su carol -c 'sudo -k' || fail "carol 無法清除 sudo 的快取"
[[ $(su carol -c 'sudo -n id -u') == 0 ]] || fail "carol 不能免密碼使用 sudo"

grep -q '^成功：.*carol' "$out/run-1.txt" || fail "第一次執行沒有回報 carol 可使用 sudo"
if [[ -f $out/run-2.txt ]]; then
  grep -q '^略過：' "$out/run-2.txt" || fail "重跑時沒有標明略過"
fi

echo "state: root=$(sha256sum <<<"$hash")"
echo "state: sudoers=$(cat /etc/sudoers /etc/sudoers.d/* | sha256sum)"
echo "state: carol=$(id -nG carol)"
