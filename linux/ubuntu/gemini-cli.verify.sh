#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
directory=/usr/local/lib/gemini-cli
link=/usr/local/bin/gemini

# 沒有備份，也沒有暫存檔
left=$(find /usr/local/bin /usr/local/lib -mindepth 1 -maxdepth 1 \
  \( -name '.provision*' -o -name 'gemini?*' ! -path "$directory" \))
[[ -z $left ]] || fail "留下備份或暫存檔：$left"

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  for log in "$out"/run-*.txt; do
    grep -q '^錯誤：gemini-cli .*校驗碼不符' "$log" || fail "$log 沒有說明校驗碼不符"
    ! grep '^成功：.*gemini-cli' "$log" >&2 || fail "$log 在失敗時回報成功"
  done
  diff -r /var/tmp/provision-case/gemini-cli "$directory" >&2 || fail "原有的 $directory 被更動"
  [[ -L $link && $(readlink "$link") == ../lib/gemini-cli/gemini.js ]] || fail "原有的 $link 被更動"
  echo "state: gemini-cli=unchanged"
  exit
fi

expected=$(sed -n 's/^gemini-cli|\([^|]*\)|.*/\1/p' "$PROVISION_TEST_SET/lib/dev-tools.sh")
major=$(sed -n 's/^PROVISION_NODEJS_MAJOR=//p' "$PROVISION_TEST_SET/lib/nodejs.sh")
[[ -n $expected && -n $major ]] || fail "讀不出期望的版本"

case $PROVISION_TEST_CASE in
default) message="已安裝 gemini-cli $expected" ;;
replace) message="gemini-cli 已由 0.0.1 換成 $expected" ;;
npm-global) message="gemini-cli 已由 0.70.0 換成 $expected" ;;
*) fail "不認得的案例：$PROVISION_TEST_CASE" ;;
esac

home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT

[[ $(node --version) == "v$major".* ]] || fail "Node.js 不是主版 $major"
[[ -L $link && $(readlink "$link") == ../lib/gemini-cli/gemini.js ]] || fail "$link 不是預期的連結"
found=$(type -a -p gemini | sort -u) || fail "PATH 中沒有 gemini"
[[ $found == "$link" ]] || fail "PATH 中的 gemini 不只有 $link：$found"
# 查版本時會寫入家目錄，所以使用暫時的
version=$(cd / && HOME=$home gemini --version </dev/null) || fail "無法執行 gemini"
[[ $version == "$expected" ]] || fail "gemini 是 $version，應為 $expected"
[[ $(stat -c '%U %a' "$directory") == 'root 755' ]] || fail "$directory 的擁有者或權限不符"
writable=$(find "$directory" ! -type l \( ! -user root -o -perm -020 -o -perm -002 \))
[[ -z $writable ]] || fail "其他使用者可以改寫：$writable"
# 有這個檔案時，gemini 會檢查更新並自動改用 npm 更新
[[ ! -e $directory/package.json ]] || fail "$directory 有 package.json，會自動更新"
[[ ! -e $directory/old.txt ]] || fail "$directory 留有舊安裝的檔案"
packages=$(cd / && HOME=$home npm root -g) || fail "無法執行 npm"
for root in "$packages" /usr/lib/node_modules /usr/local/lib/node_modules; do
  [[ ! -e $root/@google/gemini-cli && ! -L $root/@google/gemini-cli ]] || fail "另有以 npm 安裝的一份：$root"
done
[[ ! -e /usr/bin/gemini && ! -L /usr/bin/gemini ]] || fail "留下了 /usr/bin/gemini"

echo "state: gemini-cli=$version"
echo "state: files=$(cd "$directory" && find . -type f -exec sha256sum {} + | sort | sha256sum)"

first=$out/run-1.txt
second=$out/run-2.txt
grep -qxF "成功：$message" "$first" || fail "第一次執行沒有回報：$message"
if [[ -e $second ]]; then
  grep -qxF "略過：gemini-cli 已是 $expected" "$second" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$second" >&2 || fail "沒有改動，不應回報成功"
fi

# 42 由 shell 計算，輸入的命令回顯時不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  if ! grep -qxF "version-42-$expected" "$login" || ! grep -qxF help-42 "$login"; then
    cat "$login" >&2
    fail "一般使用者登入後不能執行 gemini"
  fi
fi
