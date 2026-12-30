#!/usr/bin/env bash
# provision:summary 安裝 Podman、skopeo、buildah 與 catatonit，並設定核心模組與資源上限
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

provision_run ubuntu/swap-off.sh
provision_run ubuntu/network.sh

packages=(podman skopeo buildah catatonit)
# 22.04 的 podman 使用 CNI，也沒有 netavark
if [[ $(. /etc/os-release && echo "$VERSION_ID") == 22.04 ]]; then
  packages+=(containernetworking-plugins golang-github-containernetworking-plugin-dnsname)
else
  packages+=(netavark aardvark-dns nftables)
fi

changed=0
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || changed=1
done
provision_install "${packages[@]}"

provision_container_modules
provision_container_limits
[[ $PROVISION_CONTAINER_CHANGED == 0 ]] || changed=1

for tool in podman skopeo buildah catatonit; do
  "$tool" --version >/dev/null || provision_die "$tool 不能執行"
done

if [[ $changed == 1 ]]; then
  provision_ok "已安裝 Podman 並完成容器的核心設定"
else
  provision_skip "Podman 與容器的核心設定已是預期的狀態"
fi

if [[ $(provision_environment) != none ]] && docker_drops_forward; then
  echo "注意：Docker 啟動時把轉送的封包預設為丟棄，重開機後 Podman 的容器才能連到外部"
fi
