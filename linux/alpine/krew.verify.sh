#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
first=$out/run-1.txt
second=$out/run-2.txt
saved=/var/lib/provision-case
expected=$(sed -n 's/^krew|\([^|]*\)|.*/\1/p' "$PROVISION_TEST_SET/lib/tools.sh")
[[ -n $expected ]] || fail "讀不到期望的版本"

# 印出目錄內每個檔案的路徑、擁有者、權限與內容；寫法與 krew.setup.sh 的 snapshot 相同
snapshot() {
  find "$1" -exec stat -c '%n %U %a %Y' {} + | sort
  find "$1" -type f -exec sha256sum {} + | sort
}

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  for file in "$out"/run-*.txt; do
    grep -q '^錯誤：krew .*校驗碼不符' "$file" || fail "$file 沒有說明校驗碼不符"
  done
  diff "$saved/root" <(snapshot /root/.krew) >&2 || fail "原有的 krew 被更動"
  echo "state: krew=unchanged"
  exit
fi

command -v git >/dev/null || fail "沒有安裝 git"
profile=/etc/profile.d/provision-krew.sh
[[ $(stat -c '%U %a' "$profile") == 'root 644' ]] || fail "$profile 的擁有者或權限不符"
echo "state: profile=$(sha256sum <"$profile")"

users=(root alice bob)
[[ $PROVISION_TEST_CASE != existing ]] || users+=(carol)
for user in "${users[@]}"; do
  home=$(getent passwd "$user" | cut -d: -f6)
  # shellcheck disable=SC2016 # 由使用者的 shell 展開
  output=$(su -s /bin/sh "$user" -c 'cd / && "$HOME/.krew/bin/kubectl-krew" version' </dev/null) ||
    fail "$user 無法執行 krew"
  grep -Eq "^GitTag +v${expected//./\\.}\$" <<<"$output" || fail "$user 的 krew 不是 $expected"
  other=$(find "$home/.krew" ! -user "$user")
  [[ -z $other ]] || fail "$home/.krew 內有不屬於 $user 的檔案：$other"
  left=$(find "$home/.krew" -name '.provision*')
  [[ -z $left ]] || fail "留下備份或暫存檔：$left"
  versions=$(ls "$home/.krew/store/krew")
  [[ $versions == "v$expected" ]] || fail "$user 留下了別的 krew 版本：$versions"
  echo "state: $user=$versions"

  message="成功：已為 $user 安裝 krew $expected"
  if [[ $PROVISION_TEST_CASE == existing ]]; then
    case $user in
    alice) message="略過：alice 的 krew 已是 $expected" ;;
    bob) message="成功：bob 的 krew 已由 0.4.4 換成 $expected" ;;
    esac
  fi
  grep -qxF "$message" "$first" || fail "第一次執行沒有輸出：$message"
  [[ ! -e $second ]] || grep -qxF "略過：$user 的 krew 已是 $expected" "$second" || fail "重跑時沒有略過 $user"
done
if [[ -e $second ]]; then
  ! grep '^成功：' "$second" >&2 || fail "重跑時沒有改動，卻回報成功"
fi

if [[ $PROVISION_TEST_CASE == existing ]]; then
  diff "$saved/alice" <(snapshot /home/alice/.krew/store) >&2 || fail "alice 已是目標版本，卻被更動"
  diff "$saved/bob" <(
    snapshot /home/bob/.krew/store/ctx
    snapshot /home/bob/.krew/receipts/ctx.yaml
  ) >&2 || fail "bob 的其他外掛被更動"
fi

# 42 由登入的 shell 計算，輸入的命令回顯時不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  for user in "${users[@]}"; do
    file=$out/login-$user.txt
    grep -q "krew-$user-42" "$file" || {
      cat "$file" >&2
      fail "$user 登入後不能執行 kubectl krew"
    }
  done
fi
