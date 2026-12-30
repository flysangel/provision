#!/usr/bin/env bash
# provision:summary 安裝 CRI-O、kubeadm、kubelet、kubectl 與 etcd 客戶端，準備 Kubernetes 節點
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/container.sh lib/kubernetes.sh lib/kubectl.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/container.sh"
. "$PROVISION_RUN_DIR/lib/kubernetes.sh"
. "$PROVISION_RUN_DIR/lib/kubectl.sh"

provision_require_root
provision_no_args "$@"
target=$(provision_kubernetes_version)
timeout=$(provision_value PROVISION_WAIT_TIMEOUT)
action=$(provision_kubernetes_action "$target")
environment=$(provision_environment)

packages=(kubeadm kubelet kubectl cri-o cri-tools)
kubernetes_url=https://pkgs.k8s.io/core:/stable:/v$target/deb/
crio_url=https://download.opensuse.org/repositories/isv:/cri-o:/stable:/v$target/deb/
kubernetes_key=/etc/apt/keyrings/provision-kubernetes.asc
crio_key=/etc/apt/keyrings/provision-cri-o.asc
kubernetes_list=/etc/apt/sources.list.d/provision-kubernetes.list
crio_list=/etc/apt/sources.list.d/provision-cri-o.list
source_files=("$kubernetes_key" "$crio_key" "$kubernetes_list" "$crio_list")

changed=0
work=
sources_pending=0

# 選定要安裝的版本前停止時，還原原本的套件來源與金鑰
cleanup() {
  local file
  [[ -n $work ]] || return 0
  if [[ $sources_pending == 1 ]]; then
    for file in "${source_files[@]}"; do
      if [[ -e $work/backup/${file##*/} ]]; then
        cp -p "$work/backup/${file##*/}" "$file"
      else
        rm -f "$file"
      fi
    done
  fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# require_source <名稱> <網址>：上游沒有這個次版本時，pkgs.k8s.io 回應 403，download.opensuse.org 回應 404
require_source() {
  local name=$1 url=$2 code deadline=$((SECONDS + timeout))
  while true; do
    code=$(curl -sSL --connect-timeout 30 --max-time 60 -o /dev/null -w '%{http_code}' "${url}Release") || code=000
    case $code in
    200) return ;;
    403 | 404) provision_die "上游的套件來源沒有 $name $target，不會改用其他版本" ;;
    esac
    ((SECONDS + 5 < deadline)) || provision_die "無法連線到 $name 的套件來源（HTTP $code）：$url"
    sleep 5
  done
}

# fetch_key <名稱> <網址> <檔案>：下載並比對指紋
fetch_key() {
  curl -fsSL --retry 3 --connect-timeout 30 -o "$3" "${2}Release.key" || provision_die "無法下載 $1 套件來源的簽章金鑰"
  provision_kubernetes_check_key "$1" "$3"
}

write_sources() {
  local file deadline=$((SECONDS + timeout))
  mkdir "$work/backup"
  for file in "${source_files[@]}"; do
    [[ ! -e $file ]] || cp -p "$file" "$work/backup/"
  done
  sources_pending=1
  provision_write_file "$kubernetes_key" 644 <"$work/kubernetes.asc"
  provision_write_file "$crio_key" 644 <"$work/cri-o.asc"
  provision_write_file "$kubernetes_list" 644 <<<"deb [signed-by=$kubernetes_key] $kubernetes_url /"
  provision_write_file "$crio_list" 644 <<<"deb [signed-by=$crio_key] $crio_url /"
  # 清單的鎖不適用 DPkg::Lock::Timeout，所以在時限內重試
  until provision_apt_get "$timeout" -o APT::Update::Error-Mode=any update; do
    ((SECONDS + 5 < deadline)) || provision_die "更新套件清單失敗，還原原本的套件來源"
    sleep 5
  done
}

# 印出上游來源中可安裝的最新版本，沒有時不輸出；apt-cache 由新到舊列出。
# cri-tools 的次版本不必與 Kubernetes 相同
latest_version() {
  local package=$1 url=$kubernetes_url prefix=$target. listed
  case $package in
  cri-o) url=$crio_url ;;
  cri-tools) prefix= ;;
  esac
  listed=$(apt-cache madison "$package")
  awk -F ' *[|] *' -v url="${url%/}" -v prefix="$prefix" '
    !found && substr($2, 1, length(prefix)) == prefix &&
      substr($3, 1, length(url)) == url && substr($3, length(url) + 1, 1) ~ /[ \/]/ { print $2; found = 1 }
  ' <<<"$listed"
}

all_held() {
  local held package
  held=$(apt-mark showhold)
  for package in "${packages[@]}"; do
    [[ $'\n'$held$'\n' == *$'\n'"$package"$'\n'* ]] || return 1
  done
}

# 印出已安裝的次版本，不含 cri-tools
installed_minors() {
  _provision_kubernetes_installed | awk '
    $1 != "cri-tools" {
      split($2, part, ".")
      minor = part[1] "." part[2]
      if (!seen[minor]++) { printf "%s%s", separator, minor; separator = "、" }
    }
  '
}

# 舊版 kubectl 的輸出是 GitVersion:"v1.27.0"，所以只取版本的部分
kubectl_version() {
  local output pattern='v[0-9]+\.[0-9]+\.[0-9]+[0-9A-Za-z.+-]*'
  output=$("$1" version --client 2>/dev/null) || return 1
  [[ $output =~ $pattern ]] || return 1
  printf '%s\n' "${BASH_REMATCH[0]}"
}

# 執行中的程式檔已被套件取代時回傳 0；上次更換後中斷，重跑時也能發現
is_outdated() {
  local pid
  pid=$(systemctl show -p MainPID --value "$1") || return 1
  [[ $pid =~ ^[1-9][0-9]*$ && $(readlink "/proc/$pid/exe") == *' (deleted)' ]]
}

crio_enabled_and_active() {
  systemctl is-enabled --quiet crio.service 2>/dev/null && systemctl is-active --quiet crio.service
}

# 印出 crictl 連到的 CRI-O 版本；連不到時以非 0 結束
runtime_version() {
  local output
  output=$(crictl version 2>/dev/null) || return 1
  awk '$1 == "RuntimeVersion:" { print $2 }' <<<"$output"
}

# 在任何改動之前確認，缺少時系統完全不變
if [[ $action != skip ]]; then
  require_source Kubernetes "$kubernetes_url"
  require_source CRI-O "$crio_url"
fi

provision_run ubuntu/swap-off.sh
provision_run ubuntu/network.sh
provision_container_modules
provision_container_limits
[[ $PROVISION_CONTAINER_CHANGED == 0 ]] || changed=1

previous=$(installed_minors)
kubelet_state=
if [[ $environment != none ]]; then
  kubelet_state=$(systemctl is-active kubelet.service 2>/dev/null) || true
fi

if [[ $action != skip ]]; then
  provision_install gpg
  work=$(mktemp -d)
  fetch_key Kubernetes "$kubernetes_url" "$work/kubernetes.asc"
  fetch_key CRI-O "$crio_url" "$work/cri-o.asc"
  write_sources

  wanted=()
  for package in "${packages[@]}"; do
    if [[ $action == complete ]] && _provision_is_installed "$package"; then
      continue
    fi
    version=$(latest_version "$package")
    [[ -n $version ]] || provision_die "上游的套件來源沒有可安裝的 $package（次版本 $target）"
    wanted+=("$package=$version")
  done
  sources_pending=0

  provision_apt_get "$timeout" install --no-install-recommends --allow-change-held-packages --allow-downgrades \
    "${wanted[@]}" || provision_die "安裝節點套件失敗：${wanted[*]}"
  for package in "${packages[@]}"; do
    _provision_is_installed "$package" || provision_die "套件沒有安裝成功：$package"
  done
  changed=1
fi

# 沒有 hold 時，一般的套件更新就會更動節點的版本
if ! all_held; then
  apt-mark hold "${packages[@]}"
  all_held || provision_die "節點套件沒有設為 hold"
  changed=1
fi

for package in etcd-client conntrack; do
  _provision_is_installed "$package" || changed=1
done
provision_install etcd-client conntrack

# PATH 中 /usr/local/bin 較前面，會蓋過節點套件的 kubectl
standalone=/usr/local/bin/kubectl
if [[ -e $standalone || -L $standalone ]]; then
  version=$(kubectl_version "$standalone") || version=無法判斷
  rm -f "$standalone"
  echo "已移除單獨安裝的 kubectl（$version），改用節點套件的 /usr/bin/kubectl"
  changed=1
fi

provision_kubernetes_config
config_changed=$PROVISION_CHANGED
[[ $config_changed == 0 ]] || changed=1

if [[ $environment != none ]]; then
  [[ $action == skip ]] || systemctl daemon-reload
  if [[ $config_changed == 1 || $action == replace ]] || is_outdated crio.service; then
    systemctl restart crio.service || provision_die "CRI-O 重新啟動失敗，原因見 journalctl -u crio"
    changed=1
  fi
  crio_enabled_and_active || changed=1
fi
provision_service crio.service

if [[ $environment == none ]]; then
  provision_skip "沒有服務管理程式，不把 kubelet 設為開機啟動"
else
  if ! systemctl is-enabled --quiet kubelet.service 2>/dev/null; then
    systemctl enable kubelet.service
    changed=1
  fi
  systemctl is-enabled --quiet kubelet.service || provision_die "kubelet 沒有設為開機啟動"
  # 加入叢集前 kubelet 會反覆重新啟動，所以不要求執行中
  if [[ $action == replace && $kubelet_state =~ ^(active|activating)$ ]] || is_outdated kubelet.service; then
    systemctl restart kubelet.service || echo "注意：kubelet 重新啟動失敗，原因見 journalctl -u kubelet"
    changed=1
  fi

  # 服務剛啟動時可能還不能連線
  runtime=
  for _ in {1..30}; do
    ! runtime=$(runtime_version) || break
    sleep 1
  done
  [[ -n $runtime ]] || provision_die "crictl 無法連線到 CRI-O"
  [[ $runtime == "$target".* ]] || provision_die "執行中的 CRI-O 是 $runtime，不是 $target"
fi

provision_kubectl_completion /usr/bin/kubectl
[[ $PROVISION_CHANGED == 0 ]] || changed=1

kubeadm=$(kubeadm version -o short) || provision_die "無法執行 kubeadm"
kubelet=$(kubelet --version) || provision_die "無法執行 kubelet"
kubectl=$(kubectl_version /usr/bin/kubectl) || provision_die "無法執行 kubectl"
crio=$(crio version 2>/dev/null | awk '$1 == "Version:" { print $2 }') || provision_die "無法執行 crio"
[[ $kubeadm == "v$target".* ]] || provision_die "kubeadm 是 $kubeadm，不是 $target"
[[ $kubelet == "Kubernetes v$target".* ]] || provision_die "kubelet 是 $kubelet，不是 $target"
[[ $kubectl == "v$target".* ]] || provision_die "kubectl 是 $kubectl，不是 $target"
[[ $crio == "$target".* ]] || provision_die "crio 是 ${crio:-無法判斷}，不是 $target"
# 22.04 的 etcdctl 沒有 version 子命令，較新的版本沒有 --version
etcdctl --version >/dev/null 2>&1 || etcdctl version >/dev/null 2>&1 || provision_die "無法執行 etcdctl"

versions="Kubernetes $kubeadm、CRI-O $crio"
if [[ $action == skip ]]; then
  provision_skip "節點套件已是 $target（$versions），不更動修補版本"
fi
if [[ $changed == 0 ]]; then
  provision_skip "Kubernetes 節點的設定與服務已是預期的狀態"
elif [[ $action == replace ]]; then
  provision_ok "已把節點由 $previous 更換成 $target（$versions）"
elif [[ $action == complete ]]; then
  provision_ok "已補上缺少的節點套件（$versions）"
else
  provision_ok "已準備 Kubernetes 節點（$versions）"
fi
