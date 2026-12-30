#!/usr/bin/env bash
set -euo pipefail

saved=/var/lib/provision-case
mkdir -p "$saved"

# 以 dd 寫滿，任何檔案系統都能啟用
make_swap() {
  dd if=/dev/zero of="$1" bs=1M count=64 2>/dev/null
  chmod 0600 "$1"
  mkswap "$1" >/dev/null
}

# 啟用中且在 fstab、啟用中但不在 fstab（路徑含空白）、只在 fstab
make_swap /case-swap
make_swap '/case swap'
make_swap /case-swap2
swapon /case-swap
swapon '/case swap'
[[ $(awk 'NR > 1' /proc/swaps | wc -l) == 2 ]]

# 不經 fstab、設為開機啟動但現在沒有啟用的 swap：重開機後只有遮罩 swap.target 能擋下它
make_swap /case-unit
unit=$(systemd-escape --path --suffix=swap /case-unit)
cat >"/etc/systemd/system/$unit" <<'EOF'
[Unit]
Description=Provision test case swap
After=systemd-remount-fs.service

[Swap]
What=/case-unit

[Install]
WantedBy=swap.target
EOF
systemctl daemon-reload
systemctl enable "$unit"

# 不能刪除的檔案：只是名稱像 swap、列在 fstab 但不是 swap、是 swap 但沒有使用
echo 'notes about swap' >/swap-notes.txt
echo 'not a swap file' >/swapfile.bak
sha256sum /swap-notes.txt /swapfile.bak /case-unit >"$saved/SHA256SUMS"

# 第一個參數放在應該被註解的行之前；其他行必須原樣保留
fstab_lines() {
  cat <<EOF
# /case-old none swap sw 0 0
$1/case-swap none swap sw 0 0
	tmpfs   /swap  tmpfs	noauto 0 0
$1/case-swap2	none	swap	sw,nofail	0	0
$1/swapfile.bak none swap sw,nofail 0 0
$1UUID=00000000-0000-4000-8000-000000000000 none swap sw,nofail 0 0
EOF
}
chmod 0644 /etc/fstab
cp /etc/fstab "$saved/fstab"
fstab_lines '' >>/etc/fstab
fstab_lines '# ' >>"$saved/fstab"
