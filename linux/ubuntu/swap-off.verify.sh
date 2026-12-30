#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

saved=/var/lib/provision-case

[[ -z $(awk 'NR > 1' /proc/swaps) ]] || fail "仍有啟用中的 swap：$(cat /proc/swaps)"
echo "state: active=none"

cmp /etc/fstab "$saved/fstab" || fail "/etc/fstab 與預期不同"
[[ $(stat -c '%U %a' /etc/fstab) == 'root 644' ]] || fail "/etc/fstab 的擁有者或權限改變"
echo "state: fstab=$(sha256sum </etc/fstab)"

for file in /case-swap '/case swap' /case-swap2; do
  [[ ! -e $file ]] || fail "沒有刪除 $file"
done
sha256sum -c "$saved/SHA256SUMS" >/dev/null || fail "不該更動的檔案被刪除或改變"
echo "state: kept=$(sha256sum <"$saved/SHA256SUMS")"

target=$(systemctl is-enabled swap.target 2>/dev/null) || true
[[ $target == masked ]] || fail "swap.target 沒有被遮罩：$target"
# 這個單元仍設為開機啟動，所以重開機後沒有啟用是遮罩的效果
unit=$(systemd-escape --path --suffix=swap /case-unit)
[[ $(systemctl is-enabled "$unit") == enabled ]] || fail "$unit 沒有設為開機啟動，無法確認遮罩的效果"
! systemctl is-active --quiet "$unit" || fail "$unit 被啟用"
echo "state: target=$target"

grep -q '^成功：' "$PROVISION_TEST_OUTPUT/run-1.txt" || fail "第一次執行沒有標明成功"
if [[ -f $PROVISION_TEST_OUTPUT/run-2.txt ]]; then
  grep -q '^略過：' "$PROVISION_TEST_OUTPUT/run-2.txt" || fail "第二次執行沒有標明略過"
fi
