#!/usr/bin/env bash
set -euo pipefail

saved=/var/lib/provision-case
packages=(kubeadm kubelet kubectl cri-o cri-tools)

apt_get() {
  env -u TERM DEBIAN_FRONTEND=noninteractive apt-get -q -y -o DPkg::Lock::Timeout=600 "$@"
}

# 清單的鎖不適用 DPkg::Lock::Timeout，所以重試
update() {
  for _ in {1..60}; do
    ! apt_get -o APT::Update::Error-Mode=any update || return 0
    sleep 5
  done
  return 1
}

# add_source <名稱> <網址>：檔名與寫法和受測腳本相同，否則 apt 會因 signed-by 不同而失敗
add_source() {
  local key=/etc/apt/keyrings/provision-$1.asc
  install -d -m 755 /etc/apt/keyrings
  curl -fsSL --retry 5 --connect-timeout 30 -o "$key" "${2}Release.key"
  chmod 644 "$key"
  echo "deb [signed-by=$key] $2 /" >"/etc/apt/sources.list.d/provision-$1.list"
}

# install_node <次版本> <Kubernetes 套件版本> <CRI-O 套件版本>
install_node() {
  add_source kubernetes "https://pkgs.k8s.io/core:/stable:/v$1/deb/"
  add_source cri-o "https://download.opensuse.org/repositories/isv:/cri-o:/stable:/v$1/deb/"
  update
  apt_get install --no-install-recommends "kubeadm=$2" "kubelet=$2" "kubectl=$2" "cri-o=$3" cri-tools
  apt-mark hold "${packages[@]}"
}

# 記下節點套件與套件來源，由驗證腳本比對；寫法與 kubernetes.verify.sh 的 snapshot 相同
save_snapshot() {
  mkdir -p "$saved"
  {
    dpkg-query -W -f '${db:Status-Abbrev} ${Package} ${Version}\n' "${packages[@]}"
    apt-mark showhold
    sha256sum /etc/apt/keyrings/provision-{kubernetes,cri-o}.asc \
      /etc/apt/sources.list.d/provision-{kubernetes,cri-o}.list
  } >"$saved/node"
}

runtime_is() {
  local output
  output=$(crictl --runtime-endpoint unix:///run/crio/crio.sock version 2>/dev/null) || return 1
  grep -q "^RuntimeVersion: *$1\." <<<"$output"
}

case $PROVISION_TEST_CASE in
other-minor)
  install_node 1.36 '1.36.*' '1.36.*'
  save_snapshot
  ;;
replace)
  install_node 1.36 '1.36.*' '1.36.*'
  # 更換後要能分辨執行中的是新的還是舊的程式
  systemctl enable --now crio.service kubelet.service
  for _ in {1..30}; do
    ! runtime_is 1.36 || exit 0
    sleep 1
  done
  echo "錯誤：CRI-O 1.36 沒有執行" >&2
  exit 1
  ;;
old-patch)
  install_node 1.37 1.37.2-1.1 1.37.3-1.1
  save_snapshot
  ;;
standalone-kubectl)
  curl -fsSL --retry 5 --connect-timeout 30 -o /usr/local/bin/kubectl \
    https://dl.k8s.io/release/v1.36.0/bin/linux/amd64/kubectl
  chmod 755 /usr/local/bin/kubectl
  [[ $(/usr/local/bin/kubectl version --client) == *v1.36.0* ]]
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
