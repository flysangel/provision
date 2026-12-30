#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

case=$PROVISION_TEST_CASE
out=$PROVISION_TEST_OUTPUT

left=$(find /tmp -maxdepth 1 -name 'provision-gitkraken.*')
[[ -z $left ]] || fail "留下了暫存檔：$left"

if [[ $case == unknown-version ]]; then
  for log in "$out"/run-*.txt; do
    grep -q '^錯誤：無法確認 GitKraken 的版本' "$log" || fail "$log 沒有說明無法確認版本"
    ! grep '^成功：' "$log" >&2 || fail "$log 回報成功"
  done
  ! installed gitkraken || fail "已安裝 gitkraken"
  echo "state: gitkraken=absent"
  exit
fi

installed gitkraken || fail "沒有安裝 gitkraken"
installed libsecret-1-0 || fail "沒有安裝 libsecret-1-0"
version=$(dpkg-query -W -f '${Version}' gitkraken)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+ && $version != 0.0.1 ]] || fail "gitkraken 的版本不符：$version"
command -v gitkraken >/dev/null || fail "沒有 gitkraken 命令"
[[ -s /usr/share/applications/gitkraken.desktop ]] || fail "沒有選單項目 gitkraken.desktop"
# 不安裝建議套件時，相依的函式庫仍要齊全
program=$(readlink -f "$(command -v gitkraken)")
libraries=$(ldd "$program" 2>/dev/null) || libraries=
[[ $libraries != *'not found'* ]] || fail "$program 缺少函式庫：$(grep 'not found' <<<"$libraries")"
echo "state: gitkraken=$version"

if [[ $case == replace ]]; then
  message="GitKraken 已由 0.0.1 換成 $version"
else
  message="已安裝 GitKraken $version"
fi
grep -qxF "成功：$message" "$out/run-1.txt" || fail "第一次執行沒有回報：$message"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：GitKraken 已是 $version" "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

if [[ $case == desktop && $PROVISION_TEST_STAGE == login ]]; then
  log=$out/login-rdp.txt
  if ! grep -q '^window: ' "$log" || grep -qx 'window: none' "$log"; then
    fail "GitKraken 沒有出現視窗；實際的輸出：$(cat "$log")"
  fi
fi
