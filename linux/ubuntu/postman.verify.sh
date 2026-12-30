#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

target=/opt/postman
package=$target/app/resources/app/package.json
menu=/usr/local/share/applications/postman.desktop
out=$PROVISION_TEST_OUTPUT

# 沒有備份，也沒有暫存目錄
left=$(find /opt -mindepth 1 -maxdepth 1 \( -name '.provision*' -o -name 'postman?*' \))
# 沒有寫入選單時，目錄可能不存在
[[ ! -d ${menu%/*} ]] || left+=$(find "${menu%/*}" -mindepth 1 -maxdepth 1 -name '.provision*')
[[ -z $left ]] || fail "留下了檔案：$left"

if [[ $PROVISION_TEST_CASE == unknown-version ]]; then
  for log in "$out"/run-*.txt; do
    grep -q '^錯誤：無法確認 Postman 的最新版本' "$log" || fail "$log 沒有說明無法確認版本"
    ! grep '^成功：' "$log" >&2 || fail "$log 失敗卻回報成功"
  done
  find "$target" -type f -exec sha256sum {} + | sort | diff /var/tmp/provision-case-postman - >&2 ||
    fail "原有的 Postman 被更動"
  [[ ! -e $menu ]] || fail "寫入了 $menu"
  echo "state: postman=unchanged"
  exit
fi

version=$(sed -nE '1,/"version"/s/.*"version": *"([^"]*)".*/\1/p' "$package") || version=
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "讀不出 Postman 的版本：${version:-沒有安裝}"
echo "state: postman=$version"
[[ ! -e $target/provision-case-old ]] || fail "舊版本的檔案還在"

found=$(find "$target" ! -user root)
[[ -z $found ]] || fail "擁有者不是 root：${found%%$'\n'*}"
found=$(find "$target" ! -type l \( ! -perm -o=r -o -perm /go=w -o -type d ! -perm -o=x \))
[[ -z $found ]] || fail "權限不符：${found%%$'\n'*}"
runuser -u nobody -- test -x "$target/Postman" || fail "一般使用者無法執行 $target/Postman"
runuser -u nobody -- test -r "$package" || fail "一般使用者無法讀取 $package"

sandboxes=$(find "$target" -type f -name chrome-sandbox)
if [[ -z $sandboxes ]]; then
  echo "state: sandbox=none"
else
  while IFS= read -r file; do
    [[ $(stat -c '%U:%G %a' "$file") == 'root:root 4755' ]] || fail "$file 的擁有者或權限不符"
    echo "state: sandbox=$file 4755"
  done <<<"$sandboxes"
fi

[[ -f $menu ]] || fail "沒有 $menu"
grep -qxF "Exec=$target/Postman %U" "$menu" || fail "$menu 的 Exec 不符"
icon=$target/app/resources/app/assets/icon.png
grep -qxF "Icon=$icon" "$menu" || fail "$menu 的 Icon 不符"
[[ -f $icon ]] || fail "沒有圖示 $icon"
echo "state: menu=$(sha256sum <"$menu")"

# 安裝目錄上層的 ELF 檔案都找得到函式庫
count=0
while IFS= read -r -d '' file; do
  [[ $(head -c 4 "$file" | tail -c 3) == ELF ]] || continue
  count=$((count + 1))
  libraries=$(ldd "$file" 2>&1) || true
  ! grep 'not found' <<<"$libraries" >&2 || fail "$file 缺少函式庫"
done < <(find "$target/app" -maxdepth 1 -type f -print0)
((count > 0)) || fail "$target/app 沒有 ELF 檔案"

message="已安裝 Postman $version"
[[ $PROVISION_TEST_CASE != replace ]] || message="Postman 已由 0.0.1 換成 $version"
grep -qxF "成功：$message" "$out/run-1.txt" || fail "第一次執行沒有回報：$message"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：Postman 已是 $version" "$out/run-2.txt" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

[[ $PROVISION_TEST_CASE == desktop && $PROVISION_TEST_STAGE == login ]] || exit 0

log=$out/login-rdp.txt
window=$(sed -n 's/^window: //p' "$log")
[[ -n $window && $window != none ]] ||
  fail "從選單開啟後沒有出現視窗；實際的輸出：$(cat "$log")"
