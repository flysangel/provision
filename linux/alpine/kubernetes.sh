#!/usr/bin/env bash
# provision:summary 準備 Kubernetes 節點：CRI-O、kubeadm、kubelet、kubectl、etcd 客戶端與節點設定
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/container.sh lib/kubernetes.sh lib/kubectl.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/container.sh"
. "$PROVISION_RUN_DIR/lib/kubernetes.sh"
. "$PROVISION_RUN_DIR/lib/kubectl.sh"

# 每行印出一個可安裝的版本：<stable|edge> <版本>。已安裝的紀錄與有標籤的套件庫不算，
# apk 不會自行選用後者；同一個版本兩邊都有時算 stable
repository_versions() {
  local policy
  policy=$(apk --no-cache policy "$1") || provision_die "無法讀取套件庫，請確認網路與 /etc/apk/repositories"
  awk '
    /^  [^ ]/ { version = $1; sub(/:$/, "", version); next }
    /^    / && $1 !~ /^@/ && $1 !~ /lib\/apk\/db\/installed$/ {
      if ($1 !~ /\/edge\//) source[version] = "stable"
      else if (!(version in source)) source[version] = "edge"
    }
    END { for (version in source) print source[version], version }
  ' <<<"$policy"
}

# 確認套件庫有目標次版本；在任何改動之前執行，失敗時系統不變
check_repositories() {
  local package versions minors available edge
  for package in kubeadm kubelet kubectl cri-o; do
    versions=$(repository_versions "$package")
    [[ -n $versions || $package != kubeadm ]] ||
      provision_die "無法從套件庫取得 kubeadm 的版本，請確認網路，以及 /etc/apk/repositories 有 community"
    minors=$(awk '$1 == "stable" { split($2, part, "."); print part[1] "." part[2] }' <<<"$versions" | sort -u -V)
    available=${minors//$'\n'/、}
    if [[ $'\n'$minors$'\n' != *$'\n'"$target"$'\n'* ]]; then
      [[ $package != cri-o ]] ||
        provision_die "套件庫沒有與 Kubernetes $target 相同次版本的 CRI-O；CRI-O 可用的次版本：${available:-沒有}"
      provision_die "套件庫沒有 Kubernetes $target（$package）；可用的次版本：${available:-沒有}"
    fi
    # 次版本的寫法不能限定來源，apk 會選較新的 edge 版本，所以先停止
    edge=$(awk -v prefix="$target." '$1 == "edge" && index($2, prefix) == 1 { print $2; exit }' <<<"$versions")
    [[ -z $edge ]] ||
      provision_die "/etc/apk/repositories 的 edge 有 $package $edge；節點不使用 edge，請先移除這個套件庫"
  done
}

service_running() {
  rc-service --quiet "$1" status >/dev/null 2>&1
}

# 與 provision_service 的判斷相同，用來得知它是否會改動
service_ready() {
  [[ -L /etc/runlevels/default/$1 || -L /etc/runlevels/boot/$1 ]] && service_running "$1"
}

# 更換套件後，還沒有重新啟動的程序使用已刪除的舊檔案；中途失敗後重跑時仍能得知
runs_replaced_file() {
  local pid
  for pid in $(pidof "$1"); do
    [[ $(readlink "/proc/$pid/exe") != *' (deleted)' ]] || return 0
  done
  return 1
}

# 印出 v 開頭的版本
kubectl_version() {
  timeout 10 "$1" version --client 2>/dev/null | sed -n 's/^Client Version: //p'
}

# 印出去掉 v 的版本；次版本與目標不同時停止
require_target() {
  local version=${2#v}
  [[ $version == "$target".* ]] || provision_die "$1 的版本不是 $target：${version:-讀不出版本}"
  printf '%s\n' "$version"
}

provision_require_root
provision_no_args "$@"
target=$(provision_kubernetes_version)
timeout=$(provision_value PROVISION_WAIT_TIMEOUT)
action=$(provision_kubernetes_action "$target")
[[ $action == skip ]] || check_repositories

provision_run alpine/swap-off.sh
provision_run alpine/network.sh

changed=0
environment=$(provision_environment)
provision_container_modules
provision_container_limits
if [[ $environment != none ]] && ! service_ready cgroups; then
  changed=1
fi
provision_service cgroups
provision_container_rshared
[[ $PROVISION_CONTAINER_CHANGED == 0 ]] || changed=1

# world 會記下次版本，一般升級不會跨次版本
if [[ $action != skip ]]; then
  installed=$(_provision_kubernetes_installed)
  packages=()
  for package in kubeadm kubelet kubectl cri-o cri-tools; do
    # 補齊時不更動已安裝的套件
    if [[ $action == complete && $'\n'$installed == *$'\n'"$package "* ]]; then
      continue
    elif [[ $package == cri-tools ]]; then
      packages+=("$package")
    else
      packages+=("$package~$target")
    fi
  done
  apk --wait "$timeout" add --no-cache "${packages[@]}" || provision_die "安裝節點套件失敗：${packages[*]}"
  changed=1
fi

# 先裝 Docker 時，cri-o 的相依由 runc 滿足而不裝 crun，所以明確安裝
packages=(crun etcd-ctl conntrack-tools)
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || changed=1
done
provision_install "${packages[@]}"

# 它在 PATH 較前面，會蓋過節點套件的 kubectl
standalone=/usr/local/bin/kubectl
if [[ -e $standalone || -L $standalone ]]; then
  version=$(kubectl_version "$standalone") || version=
  rm -f "$standalone"
  echo "已移除單獨安裝的 kubectl（${version:-無法判斷}）"
  changed=1
fi

provision_kubernetes_config
[[ $PROVISION_CHANGED == 0 ]] || changed=1

if [[ $environment == none ]]; then
  provision_service crio
  provision_skip "沒有服務管理程式，不把 kubelet 設為開機啟動"
else
  restart_kubelet=false
  if service_running kubelet && runs_replaced_file kubelet; then
    restart_kubelet=true
  fi

  # socket 在啟動時建立；設定檔比它新，表示執行中的 CRI-O 還沒有讀取
  if service_running crio &&
    { runs_replaced_file crio || [[ /etc/crio/crio.conf.d/20-provision.conf -nt /run/crio/crio.sock ]]; }; then
    rc-service crio restart || provision_die "crio 重新啟動失敗"
    changed=1
  fi
  service_ready crio || changed=1
  provision_service crio
  # 服務剛啟動時可能還不能連線
  for _ in {1..30}; do
    ! crictl version >/dev/null 2>&1 || break
    sleep 1
  done
  crictl version >/dev/null || provision_die "crictl 無法連線到 CRI-O"

  # 加入叢集前 kubelet 會反覆停止，所以只設為開機啟動，不要求執行中
  if [[ ! -L /etc/runlevels/default/kubelet ]]; then
    rc-update add kubelet default
    [[ -L /etc/runlevels/default/kubelet ]] || provision_die "kubelet 沒有設為開機啟動"
    changed=1
  fi
  if $restart_kubelet; then
    rc-service kubelet restart || echo "kubelet 沒有重新啟動；加入叢集前屬於正常"
    changed=1
  fi
fi

provision_kubectl_completion /usr/bin/kubectl
[[ $PROVISION_CHANGED == 0 ]] || changed=1

# 讀回實際的版本
version=$(kubeadm version -o short) || provision_die "無法執行 kubeadm"
kubernetes=$(require_target kubeadm "$version")
version=$(kubelet --version) || provision_die "無法執行 kubelet"
require_target kubelet "${version#Kubernetes }" >/dev/null
version=$(kubectl_version /usr/bin/kubectl) || provision_die "無法執行 kubectl"
require_target kubectl "$version" >/dev/null
version=$(crio version 2>/dev/null | awk '$1 == "Version:" { print $2 }') || provision_die "無法執行 crio"
crio=$(require_target crio "$version")
etcdctl version >/dev/null || provision_die "無法執行 etcdctl"

if [[ $action == skip ]]; then
  provision_skip "節點套件已是 Kubernetes $kubernetes 與 CRI-O $crio，不更動版本"
fi
if [[ $changed == 1 ]]; then
  provision_ok "已準備 Kubernetes $kubernetes 節點（CRI-O $crio）"
fi
