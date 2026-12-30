#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

tool=intellij-idea
directory=/opt/$tool
menu=/usr/local/share/applications/$tool.desktop
out=$PROVISION_TEST_OUTPUT

# 沒有備份，也沒有暫存目錄
left=$(find /opt -mindepth 1 -maxdepth 1 \( -name '.provision*' -o -name "$tool?*" \))
[[ -z $left ]] || fail "留下了檔案：$left"

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  for log in "$out"/run-*.txt; do
    grep -Eq "^錯誤：.*/idea-[^/ ]*\.tar\.gz 的校驗碼不符：預期 0{64}，實際 [0-9a-f]{64}$" "$log" ||
      fail "$log 沒有說明校驗碼不符"
    ! grep '^成功：' "$log" >&2 || fail "$log 在失敗時回報成功"
  done
  diff -r /var/tmp/provision-case-idea "$directory" >&2 || fail "原有的 $directory 被更動"
  [[ ! -e $menu ]] || fail "失敗時不應寫入選單項目"
  echo "state: $tool=unchanged"
  exit
fi

expected=$(sed -n "s/^$tool|\([^|]*\)|.*/\1/p" "$PROVISION_TEST_SET/lib/desktop-apps.sh")
[[ -n $expected ]] || fail "讀不到期望的版本"
information=$directory/product-info.json
[[ -f $information ]] || fail "沒有 $information"
actual=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$information")
[[ $actual == "$expected" ]] || fail "$tool 是 $actual，應為 $expected"
grep -Eq '"productCode"[[:space:]]*:[[:space:]]*"IC"' "$information" || fail "productCode 不是 IC"
[[ ! -e $directory/provision-case-marker ]] || fail "舊版本的檔案仍在"

[[ $(stat -c %U "$directory") == root ]] || fail "$directory 不屬於 root"
others=$(find "$directory" ! -user root -print -quit)
[[ -z $others ]] || fail "不屬於 root：$others"
runuser -u nobody -- test -x "$directory/bin/idea" || fail "一般使用者不能執行 $directory/bin/idea"

# 開啟視窗需要的函式庫都找得到；libjvm 由啟動中的 Java 提供
for library in libawt_xawt.so libfontmanager.so; do
  [[ -f $directory/jbr/lib/$library ]] || fail "沒有 $directory/jbr/lib/$library"
  missing=$(ldd "$directory/jbr/lib/$library" | grep 'not found' | grep -v 'libjvm\.so' || true)
  [[ -z $missing ]] || fail "$library 缺少函式庫：$missing"
done

[[ -f $menu ]] || fail "沒有選單項目"
[[ $(stat -c '%U %a' "$menu") == 'root 644' ]] || fail "$menu 的擁有者或權限不符"
grep -qxF 'Name=IntelliJ IDEA' "$menu" || fail "$menu 的名稱不符"
program=$(sed -n 's/^Exec=\([^ ]*\).*/\1/p' "$menu")
[[ $program == "$directory/bin/idea" && -x $program ]] || fail "$menu 的 Exec 沒有指到可執行檔：$program"
icon=$(sed -n 's/^Icon=//p' "$menu")
[[ -s $icon ]] || fail "$menu 的 Icon 沒有指到存在的檔案：$icon"

# 目錄很大，不逐一計算校驗碼
echo "state: $tool=$actual"
echo "state: information=$(sha256sum <"$information")"
echo "state: files=$(find "$directory" | wc -l)"
echo "state: menu=$(sha256sum <"$menu")"

message="已安裝 $tool $expected"
[[ $PROVISION_TEST_CASE != replace ]] || message="$tool 已由 0.0.1 換成 $expected"
grep -qxF "成功：$message" "$out/run-1.txt" || fail "第一次執行沒有回報：$message"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：$tool 已是 $expected" "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

[[ $PROVISION_TEST_CASE == desktop && $PROVISION_TEST_STAGE == login ]] || exit 0

log=$out/login-rdp.txt
window=$(sed -n 's/^window: //p' "$log")
[[ -n $window && $window != none ]] ||
  fail "從選單開啟後沒有出現視窗；實際的輸出：$(cat "$log")"
# 視窗與選單項目的類別相同，工作列才能對應
class=$(sed -n 's/^StartupWMClass=//p' "$menu")
grep '^class: ' "$log" | grep -qF "\"$class\"" ||
  fail "視窗的 WM_CLASS 不是 $class；實際的輸出：$(cat "$log")"
