#!/usr/bin/env bash
# provision:summary 安裝 Docker 與 Compose，並啟動服務
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

service_ready() {
  [[ -L /etc/runlevels/default/docker || -L /etc/runlevels/boot/docker ]] &&
    rc-service --quiet docker status >/dev/null 2>&1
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

packages=(docker docker-cli-compose)
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || changed=true
done
provision_install "${packages[@]}"

if [[ $environment != none ]]; then
  service_ready || changed=true
fi
provision_service docker

client=$(docker --version) || provision_die "無法執行 docker"
compose=$(docker compose version --short) || provision_die "無法執行 docker compose"
if [[ $environment != none ]]; then
  # 服務剛啟動時可能還不能連線
  for _ in {1..30}; do
    ! server_version >/dev/null || break
    sleep 1
  done
  server_version >/dev/null || provision_die "無法連線到 Docker 服務"
fi

if $changed; then
  provision_ok "已安裝 $client 與 Compose $compose"
else
  provision_skip "Docker 沒有變更（$client、Compose $compose）"
fi
