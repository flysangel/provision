#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

# 重開機後服務可能還在啟動，所以重試
retry() {
  for _ in {1..60}; do
    ! "$@" || return 0
    sleep 1
  done
  return 1
}

out=$PROVISION_TEST_OUTPUT
saved=/var/lib/provision-case
packages=(kubeadm kubelet kubectl cri-o cri-tools)
modules=(br_netfilter overlay nf_conntrack fuse)
limits=(
  'fs.inotify.max_user_watches = 1048576'
  'fs.inotify.max_user_instances = 512'
  'net.netfilter.nf_conntrack_max = 524288'
  'net.bridge.bridge-nf-call-iptables = 1'
)
source_files=(/etc/apt/keyrings/provision-{kubernetes,cri-o}.asc
  /etc/apt/sources.list.d/provision-{kubernetes,cri-o}.list)
default=$(sed -n 's/^PROVISION_KUBERNETES_DEFAULT=//p' "$PROVISION_TEST_SET/lib/kubernetes.sh")
[[ -n $default ]] || fail "讀不出預設的次版本"
target=${PROVISION_KUBERNETES_VERSION:-$default}

# 每次執行的輸出都有符合的行
expect_line() {
  local file
  for file in "$out"/run-*.txt; do
    grep -Eq "$1" "$file" || fail "$file 沒有符合的輸出：$1"
  done
}

# expect_file <名稱> <路徑> <每一行...>：內容完全相同
expect_file() {
  local name=$1 path=$2
  shift 2
  cmp "$path" <(printf '%s\n' "$@") >&2 || fail "$path 的內容與預期不同"
  echo "state: $name=$(sha256sum <"$path")"
}

# 寫法與 kubernetes.setup.sh 的 save_snapshot 相同
snapshot() {
  dpkg-query -W -f '${db:Status-Abbrev} ${Package} ${Version}\n' "${packages[@]}"
  apt-mark showhold
  sha256sum "${source_files[@]}"
}

# 節點套件、hold 與套件來源和前置腳本記下的相同
expect_same_node() {
  diff "$saved/node" <(snapshot) >&2 || fail "節點套件或套件來源被更動"
  echo "state: node=$(sha256sum <"$saved/node")"
}

# 停止時沒有做任何一步，包含串接的腳本
expect_no_settings() {
  local file target_state
  for file in /etc/sysctl.d/zz-provision-network.conf /etc/sysctl.d/zz-provision-containers.conf \
    /etc/modules-load.d/provision-containers.conf /etc/crio/crio.conf.d/20-provision.conf; do
    [[ ! -e $file ]] || fail "停止前寫入了 $file"
  done
  target_state=$(systemctl is-enabled swap.target 2>/dev/null) || true
  [[ $target_state != masked ]] || fail "停止前停用了 swap"
  for file in "$out"/run-*.txt; do
    ! grep '^成功：' "$file" >&2 || fail "$file 停止時不應回報成功"
  done
  echo "state: settings=none"
}

expect_no_node() {
  local file package
  for package in "${packages[@]}"; do
    [[ $(dpkg-query -W -f '${db:Status-Status}' "$package" 2>/dev/null) != installed ]] || fail "安裝了 $package"
  done
  for file in "${source_files[@]}"; do
    [[ ! -e $file ]] || fail "停止前寫入了 $file"
  done
  echo "state: node=none"
}

# 內建在核心的模組不一定有 /sys/module 的目錄
module_loaded() {
  [[ -d /sys/module/$1 ]] || grep -q "/$1\.ko" "/lib/modules/$(uname -r)/modules.builtin" 2>/dev/null
}

parameter_is() {
  local path=/proc/sys/${1//./\/}
  [[ -r $path && $(<"$path") == "$2" ]]
}

# crictl 連到的 CRI-O 是目標次版本；執行中的程式沒有更換時會是舊的版本
runtime_ready() {
  local output
  systemctl is-active --quiet crio.service || return 1
  output=$(crictl version 2>/dev/null) || return 1
  runtime=$(awk '$1 == "RuntimeVersion:" { print $2 }' <<<"$output")
  [[ $runtime == "$target".* ]]
}

case $PROVISION_TEST_CASE in
missing-version)
  expect_line "^錯誤：.*沒有 Kubernetes ${target//./\\.}"
  expect_no_settings
  expect_no_node
  exit
  ;;
missing-cri-o)
  expect_line "^錯誤：.*沒有 CRI-O ${target//./\\.}"
  expect_no_settings
  expect_no_node
  exit
  ;;
other-minor)
  expect_line "^錯誤：.*kubeadm 1\.36\..*預設是 ${default//./\\.}"
  expect_line '^錯誤：.*PROVISION_KUBERNETES_VERSION'
  expect_no_settings
  expect_same_node
  exit
  ;;
old-patch)
  [[ $(dpkg-query -W -f '${Version}' kubeadm) == 1.37.2-1.1 ]] || fail "kubeadm 的修補版本被更動"
  [[ $(dpkg-query -W -f '${Version}' cri-o) == 1.37.3-1.1 ]] || fail "cri-o 的修補版本被更動"
  expect_line '^略過：節點套件已是 1\.37（Kubernetes v1\.37\.2、CRI-O 1\.37\.3）'
  expect_same_node
  ;;
esac

# CRI-O 與 Kubernetes 的次版本都等於目標
kubeadm=$(kubeadm version -o short) || fail "無法執行 kubeadm"
kubelet=$(kubelet --version) || fail "無法執行 kubelet"
kubectl=$(kubectl version --client) || fail "無法執行 kubectl"
kubectl=$(sed -n 's/^Client Version: *//p' <<<"$kubectl")
crio=$(crio version 2>/dev/null | awk '$1 == "Version:" { print $2 }') || fail "無法執行 crio"
[[ $kubeadm == "v$target".* ]] || fail "kubeadm 是 $kubeadm，應為 $target"
[[ $kubelet == "Kubernetes v$target".* ]] || fail "kubelet 是 $kubelet，應為 $target"
[[ $kubectl == "v$target".* ]] || fail "kubectl 是 $kubectl，應為 $target"
[[ $crio == "$target".* ]] || fail "crio 是 $crio，應為 $target"
crictl=$(crictl --version) || fail "無法執行 crictl"
# 較舊的 etcdctl 沒有 version 子命令，較新的沒有 --version
etcdctl=$(etcdctl --version 2>/dev/null) || etcdctl=$(etcdctl version 2>/dev/null) || fail "無法執行 etcdctl"
command -v conntrack >/dev/null || fail "沒有 conntrack"
echo "state: kubeadm=$kubeadm"
echo "state: kubelet=$kubelet"
echo "state: kubectl=$kubectl"
echo "state: crio=$crio"
echo "state: crictl=$crictl"
echo "state: etcdctl=${etcdctl%%$'\n'*}"

held=$(apt-mark showhold)
for package in "${packages[@]}"; do
  grep -qxF "$package" <<<"$held" || fail "$package 沒有設為 hold"
done
echo "state: hold=yes"

# 執行的是節點套件的 kubectl
[[ ! -e /usr/local/bin/kubectl && ! -L /usr/local/bin/kubectl ]] || fail "沒有移除 /usr/local/bin/kubectl"
[[ $(command -v kubectl) == /usr/bin/kubectl ]] || fail "kubectl 是 $(command -v kubectl)"

expect_file kubernetes-source /etc/apt/sources.list.d/provision-kubernetes.list \
  "deb [signed-by=/etc/apt/keyrings/provision-kubernetes.asc] https://pkgs.k8s.io/core:/stable:/v$target/deb/ /"
expect_file crio-source /etc/apt/sources.list.d/provision-cri-o.list \
  "deb [signed-by=/etc/apt/keyrings/provision-cri-o.asc] https://download.opensuse.org/repositories/isv:/cri-o:/stable:/v$target/deb/ /"
for file in "${source_files[@]}"; do
  [[ $(stat -c '%U %a' "$file") == 'root 644' ]] || fail "$file 的擁有者或權限不符"
  echo "state: ${file##*/}=$(sha256sum <"$file")"
done

config=/etc/crio/crio.conf.d/20-provision.conf
for line in 'cgroup_manager = "systemd"' 'conmon_cgroup = "pod"' 'default_runtime = "crun"' \
  '  "SETFCAP",' '  "AUDIT_WRITE",' '  "SYS_CHROOT",' '  "NET_RAW",' \
  'plugin_dirs = ["/opt/cni/bin/", "/usr/libexec/cni/"]'; do
  grep -qxF -e "$line" "$config" || fail "$config 沒有 $line"
done
echo "state: crio-config=$(sha256sum <"$config")"
expect_file crictl-config /etc/crictl.yaml \
  'runtime-endpoint: unix:///run/crio/crio.sock' 'image-endpoint: unix:///run/crio/crio.sock'
expect_file modules /etc/modules-load.d/provision-containers.conf "${modules[@]}"
expect_file limits /etc/sysctl.d/zz-provision-containers.conf "${limits[@]}"

completion=/usr/local/share/bash-completion/completions/kubectl
grep -q __start_kubectl "$completion" || fail "$completion 不是 kubectl 的補全"
[[ $(dpkg-query -W -f '${db:Status-Status}' bash-completion) == installed ]] || fail "沒有安裝 bash-completion"
echo "state: completion=$(sha256sum <"$completion")"

# 第一次有改動；第二次全部略過，串接的腳本也不回報成功
first=$out/run-1.txt
second=$out/run-2.txt
case $PROVISION_TEST_CASE in
replace)
  grep -q "^成功：已把節點由 1\.36 更換成 ${target//./\\.}（Kubernetes v" "$first" || fail "沒有說明原本與新的次版本"
  ;;
*)
  grep -q "^成功：已準備 Kubernetes 節點（Kubernetes v${target//./\\.}" "$first" || fail "第一次執行沒有回報成功"
  ;;
esac
if [[ $PROVISION_TEST_CASE == standalone-kubectl ]]; then
  grep -q '^已移除單獨安裝的 kubectl（v1\.36\.0）' "$first" || fail "沒有說明已移除單獨安裝的 kubectl"
else
  ! grep '已移除單獨安裝的 kubectl' "$first" >&2 || fail "沒有單獨安裝的 kubectl，卻說明已移除"
fi
if [[ -e $second ]]; then
  grep -q "^略過：節點套件已是 ${target//./\\.}（" "$second" || fail "第二次執行沒有略過節點套件"
  grep -q '^略過：Kubernetes 節點的設定與服務' "$second" || fail "第二次執行沒有標明略過"
  ! grep -E '^成功：|已移除單獨安裝' "$second" >&2 || fail "第二次執行沒有改動，卻回報改動"
fi

if [[ $PROVISION_TEST_ENVIRONMENT != vm ]]; then
  expect_line '^略過：.*不停用'
  expect_line '^略過：.*不載入核心模組'
  expect_line '^略過：.*不套用資源上限'
fi
if [[ $PROVISION_TEST_ENVIRONMENT == container ]]; then
  expect_line '^略過：.*不啟動 crio'
  expect_line '^略過：.*不把 kubelet 設為開機啟動'
  ! grep -qsx crio /proc/[0-9]*/comm || fail "crio 不應執行"
  exit
fi

runtime=
systemctl is-enabled --quiet crio.service || fail "crio 沒有設為開機啟動"
systemctl is-enabled --quiet kubelet.service || fail "kubelet 沒有設為開機啟動"
retry runtime_ready || fail "CRI-O 沒有執行，或執行中的版本不是 $target：${runtime:-無法連線}"
echo "state: crio-enabled=yes"
echo "state: kubelet-enabled=yes"
echo "state: runtime=$runtime"

retry parameter_is net.ipv4.ip_forward 1 || fail "沒有開啟 IPv4 轉送"
echo "state: ip_forward=1"
[[ $PROVISION_TEST_ENVIRONMENT == vm ]] || exit 0

for module in "${modules[@]}"; do
  retry module_loaded "$module" || fail "核心模組沒有載入：$module"
  echo "state: module-$module=loaded"
done
for limit in "${limits[@]}"; do
  retry parameter_is "${limit%% = *}" "${limit##* = }" || fail "資源上限沒有生效：$limit"
  echo "state: ${limit%% = *}=${limit##* = }"
done
[[ -z $(awk 'NR > 1' /proc/swaps) ]] || fail "仍有啟用中的 swap：$(cat /proc/swaps)"
echo "state: swap=none"

# 42 由 shell 計算，輸入的命令回顯時不會出現這些內容
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  for mark in which-/usr/bin/kubectl-42 completion-42; do
    grep -qF -e "$mark" "$login" || {
      cat "$login" >&2
      fail "登入後的命令沒有成功：$mark"
    }
  done
fi
