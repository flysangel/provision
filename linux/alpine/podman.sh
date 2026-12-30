#!/usr/bin/env bash
# provision:summary 安裝 Podman、skopeo、buildah 與 catatonit，並設定核心模組、資源上限與 shared 掛載
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/container.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/container.sh"

provision_require_root
provision_no_args "$@"

# 主機原本沒有開啟轉送時，Docker 啟動會把 FORWARD 的預設改為丟棄；重開機後先開啟轉送，就不會再發生
docker_drops_forward() {
  local rules
  command -v dockerd >/dev/null && command -v iptables >/dev/null || return 1
  rules=$(iptables -S FORWARD 2>/dev/null) || return 1
  [[ $'\n'$rules$'\n' == *$'\n-P FORWARD DROP\n'* ]]
}

# 與 provision_service 的判斷相同，用來得知它是否會改動
cgroups_ready() {
  [[ -L /etc/runlevels/default/cgroups || -L /etc/runlevels/boot/cgroups ]] &&
    rc-service --quiet cgroups status >/dev/null 2>&1
}

provision_run alpine/swap-off.sh
provision_run alpine/network.sh

packages=(podman skopeo buildah catatonit nftables)

changed=0
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || changed=1
done
provision_install "${packages[@]}"

provision_container_modules
provision_container_limits
environment=$(provision_environment)
if [[ $environment != none ]] && ! cgroups_ready; then
  changed=1
fi
provision_service cgroups
provision_container_rshared
[[ $PROVISION_CONTAINER_CHANGED == 0 ]] || changed=1

for tool in podman skopeo buildah catatonit; do
  "$tool" --version >/dev/null || provision_die "$tool 不能執行"
done

if [[ $changed == 1 ]]; then
  provision_ok "已安裝 Podman 並完成容器的核心設定"
else
  provision_skip "Podman 與容器的核心設定已是預期的狀態"
fi

if [[ $environment != none ]] && docker_drops_forward; then
  echo "注意：Docker 啟動時把轉送的封包預設為丟棄，重開機後 Podman 的容器才能連到外部"
fi
