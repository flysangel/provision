#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

digest() {
  sha256sum "$1" | cut -d' ' -f1
}

conf=/etc/chrony/chrony.conf
echo "state: localtime=$(readlink /etc/localtime || echo none)"

if [[ $PROVISION_TEST_CASE == bad-timezone ]]; then
  [[ $(readlink /etc/localtime || true) != *No/Where ]] || fail "時區被設為不存在的值"
  if [[ -e $conf ]]; then
    ! grep -q 'tock\.stdtime\.gov\.tw' "$conf" || fail "停止前已改動 $conf"
    echo "state: conf=$(digest "$conf")"
  fi
  for file in "$PROVISION_TEST_OUTPUT"/run-*.txt; do
    grep -q '^錯誤：PROVISION_TIMEZONE ' "$file" || fail "$file 沒有說明時區無效"
  done
  exit
fi

timezone=${PROVISION_TIMEZONE:-Asia/Taipei}
server=${PROVISION_NTP_SERVER:-tock.stdtime.gov.tw}
case $timezone in
Asia/Taipei) offset=+0800 ;;
Europe/London) offset=+0100 ;;
*) fail "案例的時區沒有預期的時差：$timezone" ;;
esac

[[ $(readlink /etc/localtime) == "/usr/share/zoneinfo/$timezone" ]] || fail "/etc/localtime 不是 $timezone"
[[ $(</etc/timezone) == "$timezone" ]] || fail "/etc/timezone 不是 $timezone"
# 固定的時間點（2026-07-03），結果不隨執行日期的夏令時間改變
[[ $(env -u TZ date -d @1783036800 +%z) == "$offset" ]] || fail "時差不是 $offset"

[[ $(grep -cE '^[[:space:]]*(server|pool|peer|refclock)[[:space:]]' "$conf") == 1 ]] || fail "$conf 不是只有一個來源"
grep -qxF "server $server iburst" "$conf" || fail "$conf 沒有使用 $server"
! grep -qE '^[[:space:]]*(confdir|sourcedir|include)[[:space:]]' "$conf" || fail "$conf 會載入其他設定"
[[ $(stat -c %a "$conf") == 644 ]] || fail "$conf 的權限不符"
echo "state: conf=$(digest "$conf")"

if [[ -e $PROVISION_TEST_OUTPUT/run-2.txt ]]; then
  grep -q '^略過：.*沒有變更' "$PROVISION_TEST_OUTPUT/run-2.txt" || fail "重跑時沒有標明略過"
fi

if [[ $PROVISION_TEST_ENVIRONMENT == container ]]; then
  ! grep -qsx chronyd /proc/[0-9]*/comm || fail "chronyd 不應執行"
  for file in "$PROVISION_TEST_OUTPUT"/run-*.txt; do
    grep -q '^略過：.*不啟動 chronyd' "$file" || fail "$file 沒有標明略過啟動"
  done
  exit
fi

[[ -L /etc/runlevels/default/chronyd || -L /etc/runlevels/boot/chronyd ]] || fail "chronyd 沒有設為開機啟動"
rc-service --quiet chronyd status >/dev/null 2>&1 || fail "chronyd 沒有執行"
! grep -qsxE 'ntpd|openntpd' /proc/[0-9]*/comm || fail "另一個校時服務正在執行"
for name in ntpd openntpd; do
  ! compgen -G "/etc/runlevels/*/$name" >/dev/null || fail "另一個校時服務 $name 仍設為開機啟動"
done
echo "state: options=$(digest /etc/conf.d/chronyd)"

file=$(grep -lsx chronyd /proc/[0-9]*/comm | head -n 1) || true
[[ -n $file ]] || fail "找不到 chronyd 的行程"
arguments=" $(tr '\0' ' ' <"${file%/comm}/cmdline") "
if [[ $PROVISION_TEST_ENVIRONMENT == system-container ]]; then
  [[ $arguments == *' -x '* ]] || fail "chronyd 沒有以 -x 執行"
else
  [[ $arguments != *' -x '* ]] || fail "chronyd 以 -x 執行，不會校時"
fi

# 重開機後可能還在解析名稱
for _ in {1..60}; do
  sources=$(chronyc -N -c 'sources -a' | cut -s -d, -f3) || sources=
  [[ $sources != "$server" ]] || break
  sleep 1
done
[[ $sources == "$server" ]] || fail "chrony 的來源不是只有 $server：${sources//$'\n'/ }"
echo "state: sources=$sources"
