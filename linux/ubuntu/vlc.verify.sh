#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
entry=/usr/share/applications/vlc.desktop

for package in vlc vlc-plugin-base vlc-plugin-qt vlc-plugin-video-output vlc-l10n; do
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$package" 2>/dev/null) == installed ]] ||
    fail "沒有安裝 $package"
done
version=$(dpkg-query -W -f '${Version}' vlc)
# vlc 拒絕以 root 執行，所以只檢查檔案
[[ $(command -v vlc) == /usr/bin/vlc ]] || fail "找不到命令 /usr/bin/vlc"
[[ -f $entry ]] || fail "沒有選單項目 $entry"

echo "state: vlc=$version"
echo "state: entry=$(sha256sum <"$entry")"

grep -qxF "成功：已安裝 VLC $version" "$out/run-1.txt" || fail "第一次執行沒有回報已安裝 VLC $version"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：VLC 已安裝，版本 $version" "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

[[ $PROVISION_TEST_CASE == desktop && $PROVISION_TEST_STAGE == login ]] || exit 0

log=$out/login-rdp.txt
# 標題不可是空的
window=$(sed -n 's/^window: //p' "$log")
[[ -n $window && $window != none ]] ||
  fail "從選單開啟後沒有出現視窗；實際的輸出：$(cat "$log")"
