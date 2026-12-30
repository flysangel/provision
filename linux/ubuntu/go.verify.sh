#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
root=/usr/local/go
profile=/etc/profile.d/provision-go.sh
expected=$(sed -n 's/^go|\([^|]*\)|.*/\1/p' "$PROVISION_TEST_SET/lib/dev-tools.sh")
[[ -n $expected ]] || fail "讀不出期望的 Go 版本"

# 沒有備份，也沒有暫存檔
found=$(find /usr/local -mindepth 1 -maxdepth 1 \( -name '.provision*' -o -name 'go?*' \))
[[ -z $found ]] || fail "留下備份或暫存檔：$found"

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  for log in "$out"/run-*.txt; do
    grep -q '^錯誤：go .*校驗碼不符' "$log" || fail "$log 沒有說明校驗碼不符"
    ! grep '^成功：' "$log" >&2 || fail "$log 不應回報成功"
  done
  diff -r "$root" /var/tmp/provision-case/go >&2 || fail "原有的 $root 被更動"
  [[ ! -e $profile && ! -L $profile ]] || fail "安裝失敗卻寫入了 $profile"
  echo "state: go=unchanged"
  exit
fi

# go 可能寫入家目錄，使用暫時的
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT

[[ -d $root && ! -L $root ]] || fail "沒有 $root"
[[ $(stat -c '%U %a' "$root") == 'root 755' ]] || fail "$root 的擁有者或權限不符"
version=$(cd / && HOME=$home GOTOOLCHAIN=local "$root/bin/go" version </dev/null) || fail "無法執行 $root/bin/go"
[[ $version == "go version go$expected linux/amd64" ]] || fail "go 是「$version」，應為 $expected"

[[ -f $profile && ! -L $profile ]] || fail "沒有 $profile"
[[ $(stat -c '%U %a' "$profile") == 'root 644' ]] || fail "$profile 的擁有者或權限不符"
for shell in sh bash; do
  found=$(env -i PATH=/usr/bin:/bin "$shell" -c ". $profile; command -v go") || found=
  [[ $found == "$root/bin/go" ]] || fail "$shell 載入 $profile 後找到的 go 是 ${found:-沒有}"
done

echo "state: go=$expected"
echo "state: binary=$(sha256sum <"$root/bin/go")"
echo "state: version-file=$(sha256sum <"$root/VERSION")"
echo "state: profile=$(sha256sum <"$profile")"

first=$out/run-1.txt
second=$out/run-2.txt
message="已安裝 go $expected"
if [[ $PROVISION_TEST_CASE == replace ]]; then
  message="go 已由 1.0.1 換成 $expected"
  [[ ! -e $root/old.txt ]] || fail "舊版本的檔案仍在 $root"
fi
grep -qxF "成功：$message" "$first" || fail "第一次執行沒有回報：$message"
grep -qxF '成功：已寫入 Go 的 PATH 設定，重新登入後生效' "$first" || fail "第一次執行沒有回報 PATH 設定"
if [[ -e $second ]]; then
  grep -qxF "略過：go 已是 $expected" "$second" || fail "重跑時沒有標明略過"
  grep -qxF '略過：Go 的 PATH 設定已是預期內容' "$second" || fail "重跑時沒有標明略過 PATH 設定"
  ! grep '^成功：' "$second" >&2 || fail "沒有改動，不應回報成功"
fi

# 42 由程式與 shell 計算，輸入的命令回顯時不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  # 終端機的輸出可能帶有控制序列與歸位字元，去掉後才能比對整行
  text=$(sed -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/\r//g' "$login")
  for mark in go-42 "version-42-go$expected"; do
    grep -qxF "$mark" <<<"$text" || {
      cat "$login" >&2
      fail "一般使用者的登入沒有通過檢查：$mark"
    }
  done
fi
