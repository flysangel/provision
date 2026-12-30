#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
alpine=false
[[ ! -f /etc/alpine-release ]] || alpine=true

client=$(docker --version) || fail "無法執行 docker"
compose=$(docker compose version --short) || fail "無法執行 docker compose"
echo "state: docker=$client"
echo "state: compose=$compose"
if ! $alpine; then
  buildx=$(docker buildx version) || fail "無法執行 docker buildx"
  echo "state: buildx=$buildx"
fi

grep -q '^成功：' "$out/run-1.txt" || fail "第一次執行沒有回報成功"
if [[ -e $out/run-2.txt ]]; then
  grep -q '^略過：Docker 沒有變更' "$out/run-2.txt" || fail "重跑時沒有標明略過"
  ! grep -q '^成功：' "$out/run-2.txt" || fail "重跑時沒有改動，不應回報成功"
fi

if [[ $PROVISION_TEST_ENVIRONMENT == container ]]; then
  ! grep -qsx dockerd /proc/[0-9]*/comm || fail "dockerd 不應執行"
  for file in "$out"/run-*.txt; do
    grep -q '^略過：.*不啟動 docker' "$file" || fail "$file 沒有標明略過啟動"
  done
  exit
fi

is_active() {
  if $alpine; then
    rc-service --quiet docker status >/dev/null 2>&1
  else
    systemctl is-active --quiet docker.service
  fi
}

if $alpine; then
  [[ -L /etc/runlevels/default/docker || -L /etc/runlevels/boot/docker ]] || fail "docker 沒有設為開機啟動"
else
  systemctl is-enabled --quiet docker.service || fail "docker 沒有設為開機啟動"
fi
echo "state: enabled=yes"

# 重開機後服務可能還在啟動
server=
for _ in {1..60}; do
  if is_active && server=$(docker info --format '{{.ServerVersion}}' 2>/dev/null) && [[ -n $server ]]; then
    break
  fi
  server=
  sleep 1
done
[[ -n $server ]] || fail "Docker 服務沒有執行，或無法連線"
echo "state: server=$server"

# 標記由容器內的 shell 計算，不會出現在終端機回顯的命令中
if [[ $PROVISION_TEST_STAGE == login ]]; then
  file=$out/login-console.txt
  grep -q 'run-box-42' "$file" || fail "docker run 沒有執行容器"
  grep -q 'compose-box-42' "$file" || fail "docker compose 沒有執行容器"
  $alpine || grep -q 'buildx-42' "$file" || fail "登入後不能執行 docker buildx"
fi
