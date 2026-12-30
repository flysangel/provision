#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

out=$PROVISION_TEST_OUTPUT
entry=/usr/share/applications/gpicview.desktop

installed gpicview || fail "沒有安裝 gpicview"
installed adwaita-icon-theme || fail "沒有安裝 adwaita-icon-theme"
command -v gpicview >/dev/null || fail "找不到 gpicview 命令"
[[ -f $entry ]] || fail "沒有選單項目 $entry"
version=$(dpkg-query -W -f '${Version}' gpicview)

echo "state: gpicview=$version"
echo "state: entry=$(sha256sum <"$entry")"

grep -qxF "成功：已安裝 gpicview $version" "$out/run-1.txt" ||
  fail "第一次執行沒有回報已安裝 gpicview $version"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：gpicview 已安裝，版本 $version" "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

[[ $PROVISION_TEST_CASE == desktop && $PROVISION_TEST_STAGE == login ]] || exit 0

log=$out/login-rdp.txt
window=$(sed -n 's/^window: //p' "$log")
[[ -n $window && $window != none ]] ||
  fail "從選單開啟後沒有出現有標題的視窗；實際的輸出：$(cat "$log")"
