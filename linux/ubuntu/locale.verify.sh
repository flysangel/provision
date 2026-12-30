#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

profile=/etc/profile.d/provision-locale.sh
files=(/etc/default/locale /etc/default/keyboard "$profile")

for file in "${files[@]}"; do
  [[ -f $file && $(stat -L -c %a "$file") == 644 ]] || fail "$file 不存在或權限不是 644"
done
[[ $(</etc/default/locale) == LANG=en_US.UTF-8 ]] || fail "系統預設語系不是 en_US.UTF-8"
for line in 'XKBMODEL="pc105"' 'XKBLAYOUT="us"' 'XKBVARIANT=""' 'XKBOPTIONS=""' 'BACKSPACE="guess"'; do
  grep -qxF "$line" /etc/default/keyboard || fail "鍵盤設定沒有 $line"
done

available=$(locale -a)
for name in en_US zh_TW; do
  grep -qxF "$name.utf8" <<<"$available" || fail "沒有語系 $name.UTF-8"
  [[ $(env LC_ALL="$name.UTF-8" locale charmap 2>&1) == UTF-8 ]] || fail "語系 $name.UTF-8 不能使用"
  grep -rqsxF "$name.UTF-8 UTF-8" /etc/locale.gen /var/lib/locales/supported.d ||
    fail "$name.UTF-8 沒有列在產生清單"
done

# 以乾淨的環境載入，分別模擬 console 與 SSH
# shellcheck disable=SC2016 # 由內層的 sh 展開
show='. "$1"; echo "$LANG $LC_ALL ${LANGUAGE-unset}"'
[[ $(env -i LANGUAGE=fr sh -c "$show" sh "$profile") == 'en_US.UTF-8 en_US.UTF-8 unset' ]] ||
  fail "console 的語系不符"
[[ $(env -i LANGUAGE=fr SSH_CONNECTION=test sh -c "$show" sh "$profile") == 'zh_TW.UTF-8 zh_TW.UTF-8 unset' ]] ||
  fail "SSH 的語系不符"

if [[ ${PROVISION_TEST_STAGE:-} == login ]]; then
  checked=0
  for file in "$PROVISION_TEST_OUTPUT"/login-*.txt; do
    case ${file##*/} in
    login-console.txt) expected=en_US.UTF-8 ;;
    login-ssh.txt) expected=zh_TW.UTF-8 ;;
    *) fail "沒有預期的登入輸出：$file" ;;
    esac
    # 回顯的命令含未展開的變數，不會與這一行相同
    grep -qxF "lang=$expected all=$expected" "$file" || fail "$file 的語系不是 $expected"
    checked=$((checked + 1))
  done
  ((checked > 0)) || fail "沒有登入輸出"
fi

for file in "${files[@]}"; do
  echo "state: $file=$(sha256sum <"$file")"
done
echo "state: locales=$(grep -xE '(en_US|zh_TW)\.utf8' <<<"$available" | sort | tr '\n' ' ')"
