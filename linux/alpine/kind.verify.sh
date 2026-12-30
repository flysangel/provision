#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
first=$out/run-1.txt
second=$out/run-2.txt
target=/usr/local/bin/kind
expected=$(sed -n 's/^kind|\([^|]*\)|.*/\1/p' "$PROVISION_TEST_SET/lib/tools.sh")
[[ -n $expected ]] || fail "讀不出期望的版本"
pattern=${expected//./\\.}

# 每次執行的輸出都有符合的行
expect_line() {
  local file
  for file in "$out"/run-*.txt; do
    grep -q "$1" "$file" || fail "$file 沒有符合的輸出：$1"
  done
}

[[ -f $target && ! -L $target ]] || fail "$target 不是一般檔案"
[[ $(stat -c '%U %a' "$target") == 'root 755' ]] || fail "$target 的擁有者或權限不符"
left=$(find /usr/local/bin -mindepth 1 -maxdepth 1 \( -name '*kind*' -o -name '.provision*' \) ! -name kind)
[[ -z $left ]] || fail "留下備份或暫存檔：$left"
output=$("$target" version) || fail "無法執行 kind"
[[ $output =~ [0-9]+\.[0-9]+\.[0-9]+ ]] || fail "讀不出 kind 的版本：$output"
version=${BASH_REMATCH[0]}
echo "state: kind=$version"
echo "state: file=$(sha256sum <"$target")"

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  # 與 kind.setup.sh 放入的內容相同
  cmp "$target" <(printf '%s\n' '#!/bin/sh' "echo 'kind v0.0.1 go1.0'") >&2 || fail "原有的 kind 被更動"
  expect_line '^錯誤：.*校驗碼不符'
  ! grep '^成功：' "$out"/run-*.txt >&2 || fail "校驗碼不符時不應回報成功"
  exit
fi

[[ $version == "$expected" ]] || fail "kind 是 $version，應為 $expected"
if [[ $PROVISION_TEST_CASE == replace ]]; then
  grep -q "^成功：kind 已由 0\.0\.1 換成 $pattern\$" "$first" || fail "沒有說明原本與新的版本"
else
  grep -q "^成功：已安裝 kind $pattern\$" "$first" || fail "第一次執行沒有回報成功"
fi
if [[ -e $second ]]; then
  grep -q "^略過：kind 已是 $pattern\$" "$second" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$second" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

case $PROVISION_TEST_CASE in
network*) ;;
*)
  if [[ $PROVISION_TEST_ENVIRONMENT == container ]]; then
    expect_line '^略過：沒有服務管理程式，不建立 kind 容器網路'
  else
    expect_line '^略過：沒有安裝 podman，不建立 kind 容器網路'
  fi
  exit
  ;;
esac

podman network exists kind || fail "沒有 kind 容器網路"
echo "state: network=kind"
if [[ $(. /etc/os-release && echo "$VERSION_ID") == 22.04 ]]; then
  config=/etc/cni/net.d/kind.conflist
  grep -Eq '"cniVersion": *"0\.4\.0"' "$config" || fail "$config 的 cniVersion 不是 0.4.0"
  echo "state: config=$(stat -c %a "$config") $(sha256sum <"$config")"
fi
grep -q '^成功：已建立 kind 容器網路' "$first" || fail "第一次執行沒有回報建立容器網路"
if [[ -e $second ]]; then
  grep -q '^略過：kind 容器網路已存在' "$second" || fail "第二次執行沒有略過容器網路"
fi

# 42 由容器內的 shell 計算，輸入的命令回顯時不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  grep -qF kind-net-42 "$login" || {
    cat "$login" >&2
    fail "不能在 kind 容器網路執行容器"
  }
fi
