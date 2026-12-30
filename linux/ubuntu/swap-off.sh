#!/usr/bin/env bash
# provision:summary 停用 swap，並刪除實際當作 swap 使用的檔案
# provision:environments vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

case $(provision_environment) in
vm | physical) ;;
*)
  provision_skip "這個環境的 swap 由主機管理，不停用 swap"
  exit 0
  ;;
esac

# fstab 中沒有被註解，且第三欄是 swap 的行
swap_line='^[[:space:]]*[^#[:space:]][^[:space:]]*[[:space:]]+[^[:space:]]+[[:space:]]+swap([[:space:]]|$)'

# /proc/swaps 與 fstab 都以八進位表示路徑中的空白與反斜線；反斜線最後才還原
decode_path() {
  local path=$1 backslash=$'\\'
  path=${path//\\040/ }
  path=${path//\\011/$'\t'}
  path=${path//\\012/$'\n'}
  printf '%s' "${path//\\134/"$backslash"}"
}

# 只刪除帶有 swap 簽章的一般檔案；簽章在第一個 4 KiB 分頁的最後 10 個位元組
remove_swap_file() {
  local signature
  [[ -f $1 && ! -L $1 ]] || return 0
  signature=$(dd if="$1" bs=1 skip=4086 count=10 2>/dev/null | tr -d '\0') || signature=
  if [[ $signature == SWAPSPACE2 || $signature == SWAP-SPACE ]]; then
    rm -f "$1"
  fi
}

# 遮罩時 is-enabled 會印出 masked，但以非 0 結束
swap_target_state() {
  systemctl is-enabled swap.target 2>/dev/null || true
}

changed=0

# 停用後立即刪除：不在 fstab 的檔案，停用後就無法再辨認
mapfile -t active < <(awk 'NR > 1 { print $1 }' /proc/swaps)
for entry in "${active[@]}"; do
  path=$(decode_path "$entry")
  swapoff "$path" || provision_die "無法停用 swap：$path；檔案已被刪除時請重開機後再執行"
  remove_swap_file "$path"
  changed=1
done

# 先刪除檔案才註解 fstab，中斷後重跑仍能從 fstab 找到檔案
if [[ -f /etc/fstab ]] && grep -Eq "$swap_line" /etc/fstab; then
  mapfile -t listed < <(awk '$1 ~ /^\// && $3 == "swap" { print $1 }' /etc/fstab)
  for entry in "${listed[@]}"; do
    remove_swap_file "$(decode_path "$entry")"
  done
  # 結尾的 x 保留檔案最後的換行
  content=$(sed -E "/$swap_line/s/^/# /" /etc/fstab && echo x)
  provision_write_file /etc/fstab "$(stat -c %a /etc/fstab)" < <(printf '%s' "${content%x}")
  # 移除由舊的 fstab 產生的 .swap 單元
  systemctl daemon-reload
  changed=1
fi

# 擋下不經 fstab 啟用的 swap，例如自動偵測的分割區
if [[ $(swap_target_state) != masked ]]; then
  systemctl mask --now swap.target
  changed=1
fi

[[ -z $(awk 'NR > 1' /proc/swaps) ]] || provision_die "仍有啟用中的 swap"
if [[ -f /etc/fstab ]] && grep -Eq "$swap_line" /etc/fstab; then
  provision_die "/etc/fstab 仍有 swap"
fi
[[ $(swap_target_state) == masked ]] || provision_die "swap.target 沒有被遮罩"

if [[ $changed == 1 ]]; then
  provision_ok "已停用 swap"
else
  provision_skip "swap 已經停用，沒有需要改動的內容"
fi
