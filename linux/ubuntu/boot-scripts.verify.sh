#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

digest() {
  sha256sum "$1" | cut -d' ' -f1
}

script=/etc/rc.local
unit=/etc/systemd/system/rc-local.service

[[ -f $script && -x $script ]] || fail "$script 不存在或不能執行"
[[ $(stat -c %a "$unit") == 644 ]] || fail "$unit 的權限不是 644"
for line in After=network.target ConditionFileIsExecutable=/etc/rc.local Type=forking \
  'ExecStart=/etc/rc.local start' TimeoutSec=0 RemainAfterExit=yes GuessMainPID=no WantedBy=multi-user.target; do
  grep -qxF "$line" "$unit" || fail "$unit 缺少 $line"
done
echo "state: script=$(stat -c %a "$script") $(digest "$script")"
echo "state: unit=$(digest "$unit")"

# 第一次有改動；第二次沒有改動，所以標明略過而不回報成功
grep -q '^成功：' "$PROVISION_TEST_OUTPUT/run-1.txt" || fail "第一次執行沒有回報成功"
second=$PROVISION_TEST_OUTPUT/run-2.txt
if [[ -e $second ]]; then
  grep -q '^略過：開機腳本服務已是預期的狀態' "$second" || fail "第二次執行沒有標明略過"
  ! grep -q '^成功：' "$second" || fail "第二次執行沒有改動，卻回報成功"
fi

if [[ $PROVISION_TEST_CASE == default ]]; then
  [[ $(stat -c %a "$script") == 755 ]] || fail "$script 的權限不是 755"
  [[ $(head -n 1 "$script") == '#!/bin/sh' && $(tail -n 1 "$script") == 'exit 0' ]] || fail "$script 的預設內容不符"
  [[ ! -e /etc/systemd/system/multi-user.target.wants/rc-local.service ]] || fail "不應設為開機啟動"
  for file in "$PROVISION_TEST_OUTPUT"/run-*.txt; do
    grep -q '^略過：.*不啟動 rc-local.service' "$file" || fail "$file 沒有標明略過啟動"
  done
  exit
fi

cmp -s "$script" <(printf '#!/bin/sh\ntouch /run/provision-case-ran\n') || fail "$script 的原內容被改動"
enabled=$(systemctl is-enabled rc-local.service) || true
[[ $enabled == enabled ]] || fail "rc-local.service 沒有設為開機啟動：$enabled"
echo "state: enabled=$enabled"
for file in "$PROVISION_TEST_OUTPUT"/run-*.txt; do
  grep -q '^略過：不立即啟動 rc-local.service' "$file" || fail "$file 沒有標明略過立即啟動"
done

if [[ $PROVISION_TEST_STAGE == reboot ]]; then
  # /run 在重開機後清空，所以標記檔代表開機腳本在這次開機執行過
  for _ in {1..60}; do
    if [[ -e /run/provision-case-ran ]] && systemctl is-active --quiet rc-local.service; then
      break
    fi
    sleep 1
  done
  [[ -e /run/provision-case-ran ]] || fail "開機腳本沒有在開機時執行"
  systemctl is-active --quiet rc-local.service || fail "rc-local.service 沒有執行"
fi
