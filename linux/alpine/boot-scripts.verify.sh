#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

link=
for file in /etc/runlevels/default/local /etc/runlevels/boot/local; do
  [[ ! -L $file ]] || link=$file
done
[[ -n $link ]] || fail "local 服務沒有設為開機啟動"
echo "state: runlevel=$link"
echo "state: script=$(sha256sum /etc/local.d/case.start | cut -d' ' -f1)"

# 第二次執行時服務已啟用，必須標明略過
if [[ -e $PROVISION_TEST_OUTPUT/run-2.txt ]]; then
  grep -q '^略過：' "$PROVISION_TEST_OUTPUT/run-2.txt" || fail "第二次執行沒有標明略過"
fi

running() {
  rc-service --quiet local status >/dev/null 2>&1
}

if [[ $PROVISION_TEST_STAGE == reboot ]]; then
  # /run 在重開機後清空，所以標記檔代表開機腳本在這次開機執行過
  for _ in {1..60}; do
    if [[ -e /run/provision-case-ran ]] && running; then
      break
    fi
    sleep 1
  done
  [[ -e /run/provision-case-ran ]] || fail "開機腳本沒有在開機時執行"
fi
running || fail "local 服務沒有執行"
