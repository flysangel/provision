#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

case=$PROVISION_TEST_CASE
out=$PROVISION_TEST_OUTPUT
group=sudo
[[ ! -f /etc/alpine-release ]] || group=wheel
marker='WARNING: default password'

if [[ $case == uid-taken ]]; then
  ! getent passwd bigred >/dev/null || fail "UID 被占用時仍建立了 bigred"
  grep -q 'UID 1001 已被 other 使用' "$out/run-1.txt" || fail "沒有說明 UID 被占用"
  echo "state: other=$(getent passwd other)"
  exit
fi

entry=$(getent passwd bigred)
hash=$(grep '^bigred:' /etc/shadow | cut -d: -f2)
uid=1001
[[ $case != uid-differs ]] || uid=1500
[[ $(id -u bigred) == "$uid" ]] || fail "UID 是 $(id -u bigred)，應為 $uid"
[[ " $(id -nG bigred) " == *" $group "* ]] || fail "bigred 不屬於 $group"
[[ $entry == *:/bin/bash ]] || fail "shell 不是 bash"
visudo -c >/dev/null || fail "sudoers 的語法有誤"

default=false
password=
case $case in
default*) default=true password=bigred ;;
given-default) default=true password=$PROVISION_BIGRED_PASSWORD ;;
custom-password | existing-update) password=$PROVISION_BIGRED_PASSWORD ;;
changed-password | uid-differs) password=$PROVISION_CASE_PASSWORD ;;
esac

# 密碼與管理群組的 sudo 都有效
cd /
if ! su bigred -c 'sudo -k -S -p "" id -u' <<<"$password" 2>/dev/null | grep -qx 0; then
  fail "bigred 不能以預期的密碼使用 sudo"
fi
# bigred 只能不帶參數執行密碼判斷
! su bigred -c 'sudo -k -n /usr/local/sbin/provision-password-check --stdin' <<<"$password" >/dev/null 2>&1 ||
  fail "bigred 可以帶參數執行密碼判斷"

for file in "$out"/run-*.txt; do
  if $default; then
    [[ $(tail -n 1 "$file") == 提醒：* ]] || fail "$file 的最後一行不是提醒"
  else
    ! grep -q '提醒：' "$file" || fail "$file 不應提醒"
    ! grep -qF -- "$password" "$file" || fail "$file 含有密碼"
  fi
done
if [[ $case == uid-differs ]]; then
  grep -q '保留原本的 UID 1500' "$out/run-1.txt" || fail "沒有說明保留 UID"
fi

for file in "$out"/login-*.txt; do
  [[ -f $file ]] || continue
  if $default; then
    grep -qF "$marker" "$file" || fail "$file 沒有提醒"
  else
    ! grep -qF "$marker" "$file" || fail "$file 不應提醒"
  fi
done

echo "state: passwd=$entry"
echo "state: groups=$(id -nG bigred)"
echo "state: password=$(sha256sum <<<"$hash")"
echo "state: files=$(cat /etc/sudoers.d/*provision* /etc/profile.d/provision-password.sh /usr/local/sbin/provision-password-check | sha256sum)"
