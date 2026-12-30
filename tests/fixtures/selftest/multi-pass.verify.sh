#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$1" >&2
  exit 1
}

file=$PROVISION_SELFTEST_STATE/value

case $PROVISION_TEST_CASE in
existing)
  expected=existing
  grep -q '^略過：' "$PROVISION_TEST_OUTPUT/run-1.txt" || fail "已有內容時沒有略過"
  ;;
random)
  expected=$PROVISION_DEMO_VALUE
  if grep -rqF -e "$expected" "$PROVISION_TEST_OUTPUT"; then
    fail "輸出含有帶入的值"
  fi
  ;;
refused)
  [[ ! -e $file ]] || fail "拒絕執行時不應寫入內容"
  echo "state: value=none"
  exit 0
  ;;
*) expected=1 ;;
esac

[[ $(<"$file") == "$expected" ]] || fail "內容不符"
echo "state: value=$(sha256sum <"$file")"
