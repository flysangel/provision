#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

package_status() {
  local status
  status=$(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) || status=
  echo "${status:-not-installed}"
}

case=$PROVISION_TEST_CASE
out=$PROVISION_TEST_OUTPUT
record=/var/lib/provision-case

for package in cloud-init cloud-init-base; do
  echo "state: $package=$(package_status "$package")"
done

if [[ $case == lock-held ]]; then
  systemctl is-active --quiet provision-case-lock.service || fail "占用套件鎖的程序已結束，案例無效"
  [[ $(package_status cloud-init) == installed ]] || fail "逾時後 cloud-init 不在了"
  [[ -f /etc/cloud/cloud.cfg && -d /var/lib/cloud ]] || fail "逾時後 cloud-init 的目錄不在了"
  for file in "$out"/run-*.txt; do
    grep -q '^錯誤：移除 cloud-init 失敗' "$file" || fail "$file 沒有說明移除失敗"
    ! grep -q '^成功：' "$file" || fail "$file 不應回報成功"
  done
  echo "state: config=$(sha256sum </etc/cloud/cloud.cfg)"
  exit
fi

for package in cloud-init cloud-init-base; do
  [[ $(package_status "$package") == not-installed ]] || fail "$package 仍在"
done
for directory in /etc/cloud /var/lib/cloud; do
  [[ ! -e $directory ]] || fail "$directory 仍在"
done
grep -q '^成功：' "$out/run-1.txt" || fail "第一次執行沒有回報成功"
if [[ -f $out/run-2.txt ]]; then
  grep -q '^略過：沒有安裝 cloud-init' "$out/run-2.txt" || fail "第二次執行沒有標明略過"
fi

if [[ $case == wait ]]; then
  sha256sum --check --status "$record/kept.sha256" || fail "要保留的檔案被改動或刪除"
  echo "state: kept=$(sha256sum <"$record/kept.sha256")"

  grep -Eq '^等待 cloud-init：[1-9][0-9]* 秒' "$out/run-1.txt" || fail "沒有等待 cloud-init"
  # 兩個時間都捨去到秒，所以移除的時間不會小於釋放的時間
  first=$(grep -Em 1 ' (remove|purge) cloud-init(-base)?:' /var/log/dpkg.log | cut -d' ' -f1,2)
  removed=$(date -d "$first" +%s)
  for name in cloud-init lock; do
    [[ -s $record/$name-released ]] || fail "$name 還沒有釋放"
    ((removed >= $(<"$record/$name-released"))) || fail "在 $name 釋放之前就移除"
  done

  cd /
  runuser -u ubuntu -- sudo -n true || fail "ubuntu 不能免密碼使用 sudo"
  [[ -n $(ip -4 route show default) ]] || fail "沒有預設路由"
  resolved=false
  for _ in {1..15}; do
    if getent hosts archive.ubuntu.com >/dev/null; then
      resolved=true
      break
    fi
    sleep 1
  done
  $resolved || fail "不能解析名稱"
fi
