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
alpine=false
[[ ! -f /etc/alpine-release ]] || alpine=true
modules=(br_netfilter overlay nf_conntrack fuse)
limits=(
  'fs.inotify.max_user_watches = 1048576'
  'fs.inotify.max_user_instances = 512'
  'net.netfilter.nf_conntrack_max = 524288'
  'net.bridge.bridge-nf-call-iptables = 1'
)

# 每次執行的輸出都標明略過，且原因符合參數
expect_skip() {
  local file
  for file in "$out"/run-*.txt; do
    grep -q "^略過：.*$1" "$file" || fail "$file 沒有標明略過：$1"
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

for tool in podman skopeo buildah catatonit; do
  version=$("$tool" --version) || fail "$tool 不能執行"
  echo "state: $tool=$version"
done

expect_file modules /etc/modules-load.d/provision-containers.conf "${modules[@]}"
expect_file limits /etc/sysctl.d/zz-provision-containers.conf "${limits[@]}"
if $alpine; then
  [[ -x /etc/init.d/provision-rshared ]] || fail "沒有可執行的 /etc/init.d/provision-rshared"
  echo "state: rshared=$(sha256sum </etc/init.d/provision-rshared)"
fi

# 第一次有改動；第二次全部略過，串接的腳本也不回報成功
grep -q '^成功：已安裝 Podman' "$out/run-1.txt" || fail "第一次執行沒有回報成功"
second=$out/run-2.txt
if [[ -e $second ]]; then
  grep -q '^略過：Podman 與容器的核心設定' "$second" || fail "第二次執行沒有標明略過"
  ! grep '^成功：' "$second" >&2 || fail "第二次執行沒有改動，卻回報成功"
fi

for file in "$out"/run-*.txt; do
  if [[ $PROVISION_TEST_CASE == after-docker ]]; then
    grep -q '^注意：.*重開機' "$file" || fail "$file 沒有提示重開機"
  else
    ! grep '^注意：' "$file" >&2 || fail "$file 不應出現注意"
  fi
done

if [[ $PROVISION_TEST_ENVIRONMENT != vm ]]; then
  expect_skip 不停用
  expect_skip 不載入核心模組
  expect_skip 不套用資源上限
  ! $alpine || expect_skip "不把 / 設為 shared 掛載"
fi
if [[ $PROVISION_TEST_ENVIRONMENT == container ]]; then
  ! $alpine || expect_skip "不啟動 cgroups"
  exit
fi

retry parameter_is net.ipv4.ip_forward 1 || fail "沒有開啟 IPv4 轉送"
echo "state: ip_forward=1"
if $alpine; then
  [[ -L /etc/runlevels/default/cgroups || -L /etc/runlevels/boot/cgroups ]] || fail "cgroups 沒有設為開機啟動"
  retry service_started cgroups || fail "cgroups 沒有執行"
  echo "state: cgroups=enabled"
fi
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
if $alpine; then
  [[ -L /etc/runlevels/boot/provision-rshared ]] || fail "provision-rshared 沒有設為開機啟動"
  retry service_started provision-rshared || fail "provision-rshared 沒有執行"
  retry root_shared || fail "/ 不是 shared 掛載"
  echo "state: root=shared"
fi

# 42 由 shell 計算，輸入的命令回顯時不會出現這些內容
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  for mark in tools-42 container-42-3.25. external-42 name-a-42 name-b-42; do
    grep -qF -e "$mark" "$login" || {
      cat "$login" >&2
      fail "登入後的命令沒有成功：$mark"
    }
  done
fi
