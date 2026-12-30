#!/usr/bin/env bash
# provision:summary 安裝 Docker、Compose 與 buildx，並啟動服務
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

service_ready() {
  systemctl is-enabled --quiet docker.service 2>/dev/null && systemctl is-active --quiet docker.service
}

# 印出連線到的 Docker 服務版本；連不到時以非 0 結束
server_version() {
  local version
  version=$(docker info --format '{{.ServerVersion}}' 2>/dev/null) || return 1
  [[ -n $version ]] || return 1
  printf '%s\n' "$version"
}

provision_require_root
provision_no_args "$@"
environment=$(provision_environment)
changed=false

packages=(docker.io docker-compose-v2 docker-buildx)
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || changed=true
done
provision_install "${packages[@]}"

if [[ $environment != none ]]; then
  service_ready || changed=true
fi
provision_service docker.service

client=$(docker --version) || provision_die "無法執行 docker"
compose=$(docker compose version --short) || provision_die "無法執行 docker compose"
docker buildx version >/dev/null || provision_die "無法執行 docker buildx"
if [[ $environment != none ]]; then
  # 服務剛啟動時可能還不能連線
  for _ in {1..30}; do
    ! server_version >/dev/null || break
    sleep 1
  done
  server_version >/dev/null || provision_die "無法連線到 Docker 服務"
fi

if $changed; then
  provision_ok "已安裝 $client、Compose $compose 與 buildx"
else
  provision_skip "Docker 沒有變更（$client、Compose $compose）"
fi
