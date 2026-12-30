#!/usr/bin/env bash
set -euo pipefail

record=/var/lib/provision-case
mkdir -p "$record"

# Incus 的映像沒有 cloud-init
install_cloud_init() {
  local count=0
  until apt-get -q -o APT::Update::Error-Mode=any update; do
    count=$((count + 1))
    ((count < 10)) || exit 1
    sleep 5
  done
  DEBIAN_FRONTEND=noninteractive apt-get -q -y -o DPkg::Lock::Timeout=300 \
    install --no-install-recommends cloud-init
  mkdir -p /etc/cloud/cloud.cfg.d /var/lib/cloud
  echo '# case' >/etc/cloud/cloud.cfg.d/99-case.cfg
  echo case >/var/lib/cloud/case
}

# hold_lock <秒數>：由獨立的服務占用 apt 的鎖，0 表示不釋放；取得鎖之後才返回
hold_lock() {
  cat >"$record/hold.py" <<'EOF'
import fcntl
import pathlib
import signal
import sys
import time

record = pathlib.Path("/var/lib/provision-case")
lock = open("/var/lib/dpkg/lock-frontend", "r+")
fcntl.lockf(lock, fcntl.LOCK_EX)
(record / "lock-held").touch()
seconds = int(sys.argv[1])
if seconds == 0:
    signal.pause()
time.sleep(seconds)
(record / "lock-released").write_text(f"{int(time.time())}\n")
EOF
  systemd-run --quiet --unit=provision-case-lock python3 "$record/hold.py" "$1"
  for _ in {1..120}; do
    [[ ! -e $record/lock-held ]] || return 0
    sleep 1
  done
  echo "錯誤：無法占用套件鎖" >&2
  exit 1
}

case $PROVISION_TEST_CASE in
wait)
  # 結束碼 2 只表示有警告
  cloud-init status --wait >/dev/null || [[ $? == 2 ]]
  kept=(/etc/netplan/50-cloud-init.yaml /etc/sudoers.d/90-cloud-init-users)
  [[ ! -e /etc/ssh/sshd_config.d/50-cloud-init.conf ]] || kept+=(/etc/ssh/sshd_config.d/50-cloud-init.conf)
  sha256sum "${kept[@]}" >"$record/kept.sha256"

  # 有 status.json 而沒有 result.json 就是執行中；鎖比 cloud-init 晚釋放，才會兩個都等到
  [[ -e /run/cloud-init/status.json && -e /run/cloud-init/result.json ]]
  hold_lock 45
  mv /run/cloud-init/result.json /run/cloud-init/result.json.case
  cat >"$record/finish.sh" <<'EOF'
sleep 20
date +%s >/var/lib/provision-case/cloud-init-released
mv /run/cloud-init/result.json.case /run/cloud-init/result.json
EOF
  systemd-run --quiet --unit=provision-case-result sh "$record/finish.sh"
  ;;
installed)
  install_cloud_init
  ;;
lock-held)
  install_cloud_init
  hold_lock 0
  ;;
esac
