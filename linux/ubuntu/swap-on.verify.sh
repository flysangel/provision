#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

no_swapfile() {
  [[ -z $(find / -maxdepth 1 -name 'swapfile*') ]] || fail "留下了 /swapfile"
  cmp /etc/fstab /var/lib/provision-case/fstab || fail "/etc/fstab 被改動"
}

# 只取路徑、類型與大小；使用量與優先序會改變
swaps=$(awk 'NR > 1 { print $1, $2, $3 }' /proc/swaps)
output=$PROVISION_TEST_OUTPUT

case $PROVISION_TEST_CASE in
fresh)
  memory=$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo)
  # 四捨五入到 GiB 再加 2；第一頁是標頭，不計入可用大小
  size=$((((memory + 524288) / 1048576 + 2) * 1048576))
  [[ $swaps == "/swapfile file $((size - 4))" ]] || fail "swap 與預期不同：$swaps"
  [[ $(stat -c '%a %U %s' /swapfile) == "600 root $((size * 1024))" ]] || fail "/swapfile 的權限或大小不符"
  [[ ! -e /swapfile.provision ]] || fail "留下了暫存檔"
  [[ $(grep -cxF '/swapfile none swap sw 0 0' /etc/fstab) == 1 ]] || fail "/etc/fstab 沒有剛好一行 /swapfile"
  grep -qxF '# /swapfile none swap sw 0 0' /etc/fstab || fail "已註解的行被改動"
  [[ $(systemctl is-enabled swap.target 2>/dev/null || true) != masked ]] || fail "swap.target 被遮罩"
  grep -q '^成功：' "$output/run-1.txt" || fail "第 1 次沒有回報成功"
  [[ ! -e $output/run-2.txt ]] || grep -q '^略過：' "$output/run-2.txt" || fail "第 2 次沒有標明略過"
  echo "state: inode=$(stat -c %i /swapfile)"
  ;;
already-active)
  [[ $swaps == "/case-swap file 65532" ]] || fail "既有的 swap 被改動：$swaps"
  no_swapfile
  for file in "$output"/run-*.txt; do
    grep -q '^略過：' "$file" || fail "$file 沒有標明略過"
  done
  ;;
no-space)
  [[ -z $swaps ]] || fail "不應有啟用中的 swap：$swaps"
  no_swapfile
  for file in "$output"/run-*.txt; do
    grep -q '^錯誤：可用空間不足' "$file" || fail "$file 沒有說明空間不足"
  done
  ;;
*) fail "不認得的案例：$PROVISION_TEST_CASE" ;;
esac

echo "state: swaps=$swaps"
echo "state: fstab=$(sha256sum </etc/fstab)"
