#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

# 重開機後服務可能還在啟動，所以重試
retry() {
  for _ in {1..30}; do
    ! "$@" || return 0
    sleep 1
  done
  return 1
}

out=$PROVISION_TEST_OUTPUT
modules=(br_netfilter overlay nf_conntrack fuse)
limits=(
  'fs.inotify.max_user_watches = 1048576'
  'fs.inotify.max_user_instances = 512'
  'net.netfilter.nf_conntrack_max = 524288'
  'net.bridge.bridge-nf-call-iptables = 1'
)

# 每次執行的輸出都有符合參數的一行
expect_output() {
  local file
  for file in "$out"/run-*.txt; do
    grep -q "$1" "$file" || fail "$file 沒有預期的輸出：$1"
  done
}

# expect_file <名稱> <路徑> <每一行...>：內容完全相同
expect_file() {
  local name=$1 path=$2
  shift 2
  cmp "$path" <(printf '%s\n' "$@") >&2 || fail "$path 的內容與預期不同"
  echo "state: $name=$(sha256sum <"$path")"
}

# 內建在核心的模組不一定有 /sys/module 的目錄
module_loaded() {
  [[ -d /sys/module/$1 ]] || grep -q "/$1\.ko" "/lib/modules/$(uname -r)/modules.builtin" 2>/dev/null
}

parameter_is() {
  local path=/proc/sys/${1//./\/}
  [[ -r $path && $(<"$path") == "$2" ]]
}

service_started() {
  rc-service --quiet "$1" status >/dev/null 2>&1
}

crictl_connected() {
  crictl version >/dev/null 2>&1
}

# 同一個掛載點可能有多層，以最後一層為準；選填欄位從第 7 欄到 - 為止
root_shared() {
  awk '
    $5 == "/" {
      shared = 0
      for (i = 7; i <= NF && $i != "-"; i++) if ($i ~ /^shared:/) shared = 1
    }
    END { exit !shared }
  ' /proc/self/mountinfo
}

# 與前置腳本的函式相同
snapshot() {
  apk info -v 2>/dev/null | sort
  sha256sum /etc/apk/world /etc/apk/repositories /etc/fstab
  awk 'NR > 1 { print "swap", $1 }' /proc/swaps
  echo "ip_forward $(</proc/sys/net/ipv4/ip_forward)"
  find /etc/runlevels /etc/init.d /etc/modules-load.d /etc/sysctl.d /etc/crio /etc/crictl.yaml 2>/dev/null | sort
}

# 預期失敗的案例：訊息正確，且套件、設定、swap 與網路都與執行前相同
if [[ $PROVISION_TEST_CASE == missing-version || $PROVISION_TEST_CASE == other-minor ]]; then
  if [[ $PROVISION_TEST_CASE == missing-version ]]; then
    expect_output '^錯誤：.*Kubernetes 1\.36.*可用的次版本：.*1\.37'
    for package in kubeadm kubelet kubectl cri-o; do
      ! apk info -e "$package" >&2 || fail "不應安裝 $package"
    done
  else
    expect_output '^錯誤：.*kubeadm 1\.37\..*預設是 1\.36'
  fi
  ! grep '^成功：' "$out"/run-*.txt >&2 || fail "執行失敗卻回報成功"
  ! grep edge /etc/apk/repositories >&2 || fail "/etc/apk/repositories 有 edge"
  current=$(snapshot) || true
  diff /root/provision-before.txt - <<<"$current" >&2 || fail "執行失敗後系統與執行前不同"
  echo "state: snapshot=$(sha256sum <<<"$current")"
  exit
fi

# 以文字讀取這一版的預設次版本，不載入函式檔
target=$(sed -n 's/^PROVISION_KUBERNETES_DEFAULT=//p' "$PROVISION_TEST_SET/lib/kubernetes.sh")
[[ -n $target ]] || fail "讀不出預設的次版本"

# CRI-O 與 Kubernetes 的次版本必須一致
kubeadm=$(kubeadm version -o short)
kubelet=$(kubelet --version)
kubectl=$(kubectl version --client | sed -n 's/^Client Version: //p')
crio=$(crio version 2>/dev/null | awk '$1 == "Version:" { print $2 }')
versions=("kubeadm=${kubeadm#v}" "kubelet=${kubelet#Kubernetes v}" "kubectl=${kubectl#v}" "crio=${crio#v}")
for version in "${versions[@]}"; do
  [[ ${version#*=} == "$target".* ]] || fail "次版本不是 $target：$version"
  echo "state: $version"
done
etcdctl version >/dev/null || fail "etcdctl 不能執行"
crun --version >/dev/null || fail "crun 不能執行"
conntrack --version >/dev/null || fail "conntrack 不能執行"
echo "state: tools=$(apk info -v 2>/dev/null | grep -E '^(cri-tools|crun|etcd-ctl|conntrack-tools)-[0-9]' | sort | tr '\n' ' ')"

[[ ! -e /usr/local/bin/kubectl && ! -L /usr/local/bin/kubectl ]] || fail "仍有 /usr/local/bin/kubectl"
[[ $(command -v kubectl) == /usr/bin/kubectl ]] || fail "執行的不是節點套件的 kubectl：$(command -v kubectl)"

expect_file modules /etc/modules-load.d/provision-containers.conf "${modules[@]}"
expect_file limits /etc/sysctl.d/zz-provision-containers.conf "${limits[@]}"
expect_file crictl /etc/crictl.yaml \
  'runtime-endpoint: unix:///run/crio/crio.sock' \
  'image-endpoint: unix:///run/crio/crio.sock'
config=/etc/crio/crio.conf.d/20-provision.conf
for line in \
  'cgroup_manager = "cgroupfs"' \
  'conmon_cgroup = "pod"' \
  'default_runtime = "crun"' \
  'plugin_dirs = ["/opt/cni/bin/", "/usr/libexec/cni/"]' \
  '  "SETFCAP",' '  "AUDIT_WRITE",' '  "SYS_CHROOT",' '  "NET_RAW",'; do
  grep -qxF -e "$line" "$config" || fail "$config 沒有這一行：$line"
done
echo "state: crio-config=$(sha256sum <"$config")"
[[ -x /etc/init.d/provision-rshared ]] || fail "沒有可執行的 /etc/init.d/provision-rshared"
echo "state: rshared=$(sha256sum </etc/init.d/provision-rshared)"

completion=/usr/local/share/bash-completion/completions/kubectl
[[ -s $completion && $(<"$completion") == "$(kubectl completion bash)" ]] || fail "$completion 不是目前的 kubectl 補全"
apk info -e bash-completion >/dev/null || fail "沒有安裝 bash-completion"
echo "state: completion=$(sha256sum <"$completion")"

# 第一次有改動；第二次全部略過，串接的腳本也不回報成功
grep -qF "成功：已準備 Kubernetes ${kubeadm#v} 節點（CRI-O ${crio#v}）" "$out/run-1.txt" || fail "第一次執行沒有回報成功"
removed='^已移除單獨安裝的 kubectl'
if [[ $PROVISION_TEST_CASE == standalone-kubectl ]]; then
  grep -q "$removed（v1\.36\.0）" "$out/run-1.txt" || fail "沒有說明已移除單獨安裝的 kubectl"
else
  ! grep "$removed" "$out/run-1.txt" >&2 || fail "沒有單獨安裝的 kubectl，卻說明已移除"
fi
second=$out/run-2.txt
if [[ -e $second ]]; then
  grep -qF "略過：節點套件已是 Kubernetes ${kubeadm#v} 與 CRI-O ${crio#v}" "$second" || fail "第二次執行沒有標明略過"
  ! grep -e '^成功：' -e "$removed" "$second" >&2 || fail "第二次執行沒有改動，卻回報有改動"
fi

if [[ $PROVISION_TEST_ENVIRONMENT != vm ]]; then
  expect_output '^略過：.*不停用 swap'
  expect_output '^略過：.*不載入核心模組'
  expect_output '^略過：.*不套用資源上限'
  expect_output '^略過：.*不把 / 設為 shared 掛載'
fi
if [[ $PROVISION_TEST_ENVIRONMENT == container ]]; then
  expect_output '^略過：.*不啟動 cgroups'
  expect_output '^略過：.*不啟動 crio'
  expect_output '^略過：.*不把 kubelet 設為開機啟動'
  exit
fi

[[ -L /etc/runlevels/default/cgroups || -L /etc/runlevels/boot/cgroups ]] || fail "cgroups 沒有設為開機啟動"
retry service_started cgroups || fail "cgroups 沒有執行"
echo "state: cgroups=enabled"
[[ -L /etc/runlevels/default/crio ]] || fail "crio 沒有設為開機啟動"
retry service_started crio || fail "crio 沒有執行"
retry crictl_connected || fail "crictl 無法連線到 CRI-O"
echo "state: crio-service=enabled"
# 加入叢集前 kubelet 會反覆停止，所以不檢查是否執行中
[[ -L /etc/runlevels/default/kubelet ]] || fail "kubelet 沒有設為開機啟動"
echo "state: kubelet-service=enabled"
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
[[ -L /etc/runlevels/boot/provision-rshared ]] || fail "provision-rshared 沒有設為開機啟動"
retry service_started provision-rshared || fail "provision-rshared 沒有執行"
retry root_shared || fail "/ 不是 shared 掛載"
echo "state: root=shared"

# 42 由 shell 計算，輸入的命令回顯時不會出現這些內容
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  for mark in kubectl-42-/usr/bin/kubectl completion-42; do
    grep -qF -e "$mark" "$login" || {
      cat "$login" >&2
      fail "登入後的命令沒有成功：$mark"
    }
  done
fi
