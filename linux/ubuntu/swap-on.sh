#!/usr/bin/env bash
# provision:summary 啟用 swap，大小為記憶體加 2 GiB
# provision:environments vm
# provision:image-build no
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

file=/swapfile
temporary=/swapfile.provision
reserve=262144 # 建立後至少保留的可用空間（kB）
renamed=

# 沒有參數時，有任何啟用中的 swap 就成立；有參數時只看該檔案
is_active() {
  awk -v file="${1:-}" 'NR > 1 && (file == "" || $1 == file) { found = 1 } END { exit !found }' /proc/swaps
}

# 印出 none、valid 或 invalid；已註解的行不算
fstab_entry() {
  awk -v file="$file" '
    $1 == file { found = 1; if ($3 != "swap" || $4 ~ /(^|,)noauto(,|$)/) invalid = 1 }
    END { print invalid ? "invalid" : found ? "valid" : "none" }
  ' /etc/fstab
}

has_signature() {
  [[ $(dd if="$1" bs=1 skip=4086 count=10 2>/dev/null | tr -d '\0') == SWAPSPACE2 ]]
}

# 建立途中失敗或中斷時不留下檔案；已啟用的檔案不能刪除
cleanup() {
  rm -f "$temporary"
  [[ -z $renamed ]] || is_active "$file" || rm -f "$file"
}

create() {
  local size available
  if [[ -L $file || (-e $file && ! -f $file) ]] || { [[ -f $file ]] && ! has_signature "$file"; }; then
    provision_die "$file 已存在但不是 swap，不覆寫"
  fi
  rm -f "$temporary"
  size=$(awk '/^MemTotal:/ { print int(($2 + 524288) / 1048576) + 2 }' /proc/meminfo)
  available=$(df -Pk / | awk 'NR == 2 { print $4 }')
  ((available >= size * 1048576 + reserve)) ||
    provision_die "可用空間不足，無法建立 $size GiB 的 swap"

  trap cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  (umask 077 && dd if=/dev/zero of="$temporary" bs=1M count="$((size * 1024))") ||
    provision_die "無法寫入 $temporary"
  mkswap "$temporary" || provision_die "無法建立 swap"
  mv -f "$temporary" "$file"
  renamed=1
  swapon "$file" || provision_die "無法啟用 $file"
  trap - EXIT HUP INT TERM
}

# 重開機後仍啟用
persist() {
  if [[ $(fstab_entry) == none ]]; then
    # 最後一行沒有換行時先補上
    [[ -z $(tail -c 1 /etc/fstab) ]] || echo >>/etc/fstab
    echo "$file none swap sw 0 0" >>/etc/fstab
  fi
  [[ $(fstab_entry) == valid ]] || provision_die "/etc/fstab 沒有 $file"
  systemctl unmask swap.target
  systemctl daemon-reload
  [[ $(systemctl is-enabled swap.target 2>/dev/null || true) != masked ]] || provision_die "swap.target 仍被遮罩"
}

provision_require_root
provision_no_args "$@"

case $(provision_environment) in
none | system-container)
  provision_skip "容器的 swap 由主機管理，不啟用"
  exit 0
  ;;
esac

if is_active && ! is_active "$file"; then
  provision_skip "已有啟用中的 swap，不改變大小"
  exit 0
fi

[[ $(fstab_entry) != invalid ]] || provision_die "/etc/fstab 已有 $file 的其他設定，請先移除"
if is_active "$file"; then
  # 前一次可能在啟用後中斷，所以仍補齊開機設定
  persist
  provision_skip "已有啟用中的 swap，不改變大小"
else
  create
  persist
  is_active "$file" || provision_die "$file 沒有啟用"
  provision_ok "已啟用 swap"
fi
