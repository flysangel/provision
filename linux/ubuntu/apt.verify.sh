#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

active() {
  [[ -f $1 ]] && grep -Eqv '^[[:space:]]*(#|$)' "$1"
}

list=/etc/apt/sources.list
deb822=/etc/apt/sources.list.d/ubuntu.sources
upgrades=/etc/apt/apt.conf.d/20auto-upgrades

for file in "$list" "$deb822" "$upgrades"; do
  if [[ -f $file ]]; then
    echo "state: $file=$(sha256sum "$file" | cut -d' ' -f1)"
  else
    echo "state: $file=absent"
  fi
done

if [[ $PROVISION_TEST_CASE == bad-mirror ]]; then
  ! grep -rqF 127.0.0.1:9 /etc/apt || fail "/etc/apt 留下無法使用的鏡射站"
  active "$list" || active "$deb822" || fail "原本的套件來源沒有還原"
  for file in "$PROVISION_TEST_OUTPUT"/run-*.txt; do
    grep -q '^錯誤：無法使用指定的套件來源更新清單' "$file" || fail "$file 沒有說明更新失敗"
    grep -q '^已還原原本的套件來源' "$file" || fail "$file 沒有標明已還原"
  done
  exit
fi

case $PROVISION_TEST_CASE in
default) mirror=http://tw.archive.ubuntu.com/ubuntu/ ;;
mirror) mirror=http://archive.ubuntu.com/ubuntu/ ;;
*) fail "不認得的案例：$PROVISION_TEST_CASE" ;;
esac

case $PROVISION_TEST_PLATFORM in
ubuntu-22.04) codename=jammy target=$list other=$deb822 ;;
ubuntu-24.04) codename=noble target=$deb822 other=$list ;;
ubuntu-26.04) codename=resolute target=$deb822 other=$list ;;
*) fail "不認得的系統版本：$PROVISION_TEST_PLATFORM" ;;
esac

[[ $(stat -c %a "$target") == 644 ]] || fail "$target 的權限不是 644"
! active "$other" || fail "$other 仍有啟用的套件來源"

targets=$(apt-get --print-uris update | sed -n "s|^'\\(.*\\)/binary-amd64/Packages.*|\\1|p" | sort -u)
expected=()
for suite in "$codename" "$codename"-{updates,security,backports}; do
  for component in main restricted universe multiverse; do
    expected+=("${mirror}dists/$suite/$component")
  done
done
[[ $targets == "$(printf '%s\n' "${expected[@]}" | sort -u)" ]] || fail "啟用的套件來源與預期不同：$targets"

# 清單確實來自這個鏡射站
policy=$(apt-cache policy)
grep -qF " ${mirror%/} $codename/main amd64 Packages" <<<"$policy" || fail "沒有取得 $mirror 的套件清單"

settings=$(apt-config dump)
for key in Update-Package-Lists Unattended-Upgrade; do
  grep -qixF "APT::Periodic::$key \"0\";" <<<"$settings" || fail "APT::Periodic::$key 沒有停用"
done

if [[ -f $PROVISION_TEST_OUTPUT/run-2.txt ]]; then
  grep -q '^略過：apt 來源' "$PROVISION_TEST_OUTPUT/run-2.txt" || fail "第二次執行沒有標明略過套件來源"
  grep -q '^略過：自動更新' "$PROVISION_TEST_OUTPUT/run-2.txt" || fail "第二次執行沒有標明略過自動更新"
fi
