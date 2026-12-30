# shellcheck shell=bash disable=SC2034
# 容器執行環境的共用函式。在 lib/system.sh 之後載入，不單獨執行。

# 任何一個函式有改動時為 1；函式不會重設為 0
PROVISION_CONTAINER_CHANGED=0

_provision_container_modules=(br_netfilter overlay nf_conntrack fuse)
_provision_container_limits=(
  'fs.inotify.max_user_watches = 1048576'
  'fs.inotify.max_user_instances = 512'
  'net.netfilter.nf_conntrack_max = 524288'
  'net.bridge.bridge-nf-call-iptables = 1'
)

# 只寫檔的環境印出略過第一個參數的原因並回傳 0；需要實際套用時回傳 1
_provision_container_file_only() {
  case $(provision_environment) in
  none) provision_skip "沒有服務管理程式，不$1" ;;
  system-container) provision_skip "系統容器的核心由主機決定，不$1" ;;
  *) return 1 ;;
  esac
}

# 內建在核心的模組不一定有 /sys/module 的目錄，所以另查核心的內建清單
_provision_container_module_loaded() {
  [[ -d /sys/module/$1 ]] ||
    grep -q "/$1\.ko" "/lib/modules/$(uname -r)/modules.builtin" 2>/dev/null
}

# 開機時由 OpenRC 的服務讀取設定檔；systemd 的對應服務固定會執行，不需啟用
_provision_container_boot_service() {
  [[ -f /etc/alpine-release && ! -L /etc/runlevels/boot/$1 && ! -L /etc/runlevels/sysinit/$1 ]] || return 0
  rc-update add "$1" boot
  [[ -L /etc/runlevels/boot/$1 ]] || provision_die "$1 沒有設為開機啟動"
  PROVISION_CONTAINER_CHANGED=1
}

# 寫入並載入核心模組
provision_container_modules() {
  local module
  provision_write_file /etc/modules-load.d/provision-containers.conf 644 < <(
    printf '%s\n' "${_provision_container_modules[@]}"
  )
  [[ $PROVISION_CHANGED == 0 ]] || PROVISION_CONTAINER_CHANGED=1
  ! _provision_container_file_only "載入核心模組" || return 0

  _provision_container_boot_service modules
  for module in "${_provision_container_modules[@]}"; do
    ! _provision_container_module_loaded "$module" || continue
    modprobe "$module" || provision_die "載入核心模組失敗：$module"
    _provision_container_module_loaded "$module" || provision_die "核心模組沒有載入：$module"
    PROVISION_CONTAINER_CHANGED=1
  done
}

# 印出第一個與設定不同的參數與目前的值；全部生效時沒有輸出
_provision_container_limit_mismatch() {
  local limit name path value
  for limit in "${_provision_container_limits[@]}"; do
    name=${limit%% = *}
    path=/proc/sys/${name//./\/}
    value=不存在
    [[ ! -r $path ]] || value=$(<"$path")
    if [[ $value != "${limit##* = }" ]]; then
      printf '%s（目前：%s）\n' "$name" "$value"
      return
    fi
  done
}

# 寫入並套用資源上限。net.netfilter 與 net.bridge 的參數在模組載入後才存在，
# 所以要在 provision_container_modules 之後執行
provision_container_limits() {
  local config=/etc/sysctl.d/zz-provision-containers.conf mismatch
  provision_write_file "$config" 644 < <(printf '%s\n' "${_provision_container_limits[@]}")
  [[ $PROVISION_CHANGED == 0 ]] || PROVISION_CONTAINER_CHANGED=1
  ! _provision_container_file_only "套用資源上限" || return 0

  _provision_container_boot_service sysctl
  mismatch=$(_provision_container_limit_mismatch)
  [[ -n $mismatch ]] || return 0
  sysctl -q -p "$config" || provision_die "套用資源上限失敗"
  mismatch=$(_provision_container_limit_mismatch)
  [[ -z $mismatch ]] || provision_die "資源上限沒有生效：$mismatch"
  PROVISION_CONTAINER_CHANGED=1
}

# 同一個掛載點可能有多層，以最後一層為準；選填欄位從第 7 欄到 - 為止
_provision_container_root_shared() {
  awk '
    $5 == "/" {
      shared = 0
      for (i = 7; i <= NF && $i != "-"; i++) if ($i ~ /^shared:/) shared = 1
    }
    END { exit !shared }
  ' /proc/self/mountinfo
}

# 只用於 Alpine：systemd 開機時已把 / 設為 shared，OpenRC 不會
provision_container_rshared() {
  local name=provision-rshared
  provision_write_file "/etc/init.d/$name" 755 <<'EOF'
#!/sbin/openrc-run

description="Make the root mount shared for container runtimes"

depend() {
	after root localmount
	before containerd crio docker kubelet podman
}

start() {
	ebegin "Making / a shared mount"
	mount --make-rshared /
	eend $?
}
EOF
  [[ $PROVISION_CHANGED == 0 ]] || PROVISION_CONTAINER_CHANGED=1
  ! _provision_container_file_only "把 / 設為 shared 掛載" || return 0

  _provision_container_boot_service "$name"
  if ! rc-service --quiet "$name" status >/dev/null 2>&1; then
    provision_service "$name"
    PROVISION_CONTAINER_CHANGED=1
  elif [[ $PROVISION_CHANGED == 1 ]] || ! _provision_container_root_shared; then
    rc-service "$name" restart || provision_die "$name 重新啟動失敗"
    PROVISION_CONTAINER_CHANGED=1
  fi
  _provision_container_root_shared || provision_die "/ 沒有設為 shared 掛載"
}
