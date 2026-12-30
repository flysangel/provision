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
key=/etc/apt/keyrings/provision-lens.asc
list=/etc/apt/sources.list.d/provision-lens.list
repository=downloads.k8slens.dev

# 指向 Lens 套件庫的來源檔
sources() {
  find /etc/apt -maxdepth 2 -type f \( -name '*.list' -o -name '*.sources' \) \
    -exec grep -lF "$repository" {} + || true
}

if [[ $PROVISION_TEST_CASE == bad-fingerprint ]]; then
  wrong=$(printf '%040d' 0)
  actual=958F4ED752DE9C0FE68C177A666A7D882011D3CE
  for log in "$out"/run-*.txt; do
    grep -q "^錯誤：lens 套件來源的簽章金鑰不符：預期 $wrong，實際 $actual$" "$log" ||
      fail "$log 沒有寫明預期與實際的指紋"
    ! grep '^成功：' "$log" >&2 || fail "$log 失敗卻回報成功"
  done
  ! installed lens || fail "已安裝 lens"
  left=$(find /etc/apt/sources.list.d /etc/apt/keyrings -name 'provision-lens*' 2>/dev/null || true)
  [[ -z $left ]] || fail "留下了檔案：$left"
  found=$(sources)
  [[ -z $found ]] || fail "來源檔指向 $repository：$found"
  echo "state: lens=absent"
  exit
fi

installed lens || fail "沒有安裝 lens"
version=$(dpkg-query -W -f '${Version}' lens)
entry=$(dpkg -L lens | grep '/applications/.*\.desktop$') || fail "lens 沒有選單項目"

[[ -s $key ]] || fail "沒有 $key"
expected="deb [arch=amd64 signed-by=$key] https://$repository/apt/debian stable main"
[[ -f $list && $(<"$list") == "$expected" ]] || fail "$list 的內容不符"
found=$(sources)
[[ $found == "$list" ]] || fail "指向 $repository 的來源檔不只 $list：$found"

echo "state: lens=$version"
echo "state: entry=${entry//$'\n'/ }"
echo "state: list=$(sha256sum <"$list")"
echo "state: key=$(sha256sum <"$key")"

grep -qxF "成功：已安裝 Lens $version" "$out/run-1.txt" || fail "第一次執行沒有回報已安裝 Lens $version"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：Lens 已安裝，版本 $version" "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

[[ $PROVISION_TEST_CASE == desktop && $PROVISION_TEST_STAGE == login ]] || exit 0

log=$out/login-rdp.txt
window=$(sed -n 's/^window: //p' "$log")
[[ -n $window && $window != none ]] ||
  fail "從選單開啟後沒有出現視窗；實際的輸出：$(cat "$log")"
