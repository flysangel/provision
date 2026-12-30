# shellcheck shell=bash
# 登入訊息與 MKS 儀表板。在 lib/common.sh 與 lib/system.sh 之後載入，不單獨執行。

# 安裝登入訊息；只在互動登入時顯示。PROVISION_CHANGED 同 provision_write_file
provision_base_motd() {
  provision_write_file /etc/profile.d/provision-motd.sh 0644 <<'EOF'
# 由 provision 的 base.sh 產生；Bash 與 BusyBox ash 都會載入，本機 console 沒有中文字型，所以使用英文
case $- in
*i*)
  echo
  echo "  Micro Kube System"
  echo "  Host    : $(hostname)"
  echo "  OS      : $(. /etc/os-release && echo "$PRETTY_NAME")"
  echo "  Kernel  : $(uname -r)"
  echo "  Address : $(ip -4 -o addr show scope global 2>/dev/null | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $4 }')"
  echo
  ;;
esac
EOF
}

# 安裝 /mks/bin/dashboard.sh，並建立放自訂內容的目錄
provision_base_dashboard_program() {
  (umask 022 && mkdir -p /mks/dialog)
  provision_write_file /mks/bin/dashboard.sh 0755 <<'EOF'
#!/usr/bin/env bash
# MKS 儀表板：每 20 秒在 tty1 重畫主機與網路的狀態，由 systemd 或 init 啟動。
# 自訂內容：把文字檔放在 /mks/dialog/<名稱>.info，依檔名順序顯示，一頁放不下時輪流換頁。
# 取不到的欄位留空，所以刻意不設定 set -e。
export LC_ALL=C PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
interval=20

# 結果放在 cpu_busy 與 cpu_total（開機以來的累計）
sample_cpu() {
  local user nice system idle iowait irq softirq steal
  read -r _ user nice system idle iowait irq softirq steal _ </proc/stat
  cpu_total=$((user + nice + system + idle + iowait + irq + softirq + steal))
  cpu_busy=$((cpu_total - idle - iowait))
}

memory_kib() {
  awk -v name="$1:" '$1 == name { print $2; exit }' /proc/meminfo
}

# KiB 換成有一位小數的 GiB
gib() {
  [[ -z $1 ]] || awk -v kib="$1" 'BEGIN { printf "%.1f GiB", kib / 1048576 }'
}

up_time() {
  local seconds
  read -r seconds _ </proc/uptime
  seconds=${seconds%.*}
  printf '%dd %02dh %02dm' $((seconds / 86400)) $((seconds % 86400 / 3600)) $((seconds % 3600 / 60))
}

# 印出 (ok) 或 (unreachable)；命令是參數，最多等 3 秒
reachable() {
  if timeout 3 "$@" >/dev/null 2>&1; then
    echo '(ok)'
  else
    echo '(unreachable)'
  fi
}

field() {
  lines+=("$(printf '  %-10s: %s' "$1" "$2")")
}

collect_system() {
  local usage='' previous_busy=$cpu_busy previous_total=$cpu_total total available disk_total disk_used
  sample_cpu
  if ((cpu_total > previous_total)); then
    usage="$(((cpu_busy - previous_busy) * 100 / (cpu_total - previous_total)))%"
  fi
  total=$(memory_kib MemTotal)
  available=$(memory_kib MemAvailable)
  read -r disk_total disk_used < <(df -Pk / 2>/dev/null | awk 'NR == 2 { print $2, $3 }')
  lines+=('System')
  field Hostname "$(hostname)"
  field Time "$(date '+%Y-%m-%d %H:%M:%S %Z')"
  field Uptime "$(up_time)"
  field CPU "$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -n 1) x $(grep -c '^processor' /proc/cpuinfo)"
  field 'CPU usage' "$usage"
  field Memory "$(gib $((total - available))) / $(gib "$total")"
  field Disk "$(gib "$disk_used") / $(gib "$disk_total")"
}

collect_network() {
  local device='' gateway='' address='' mac='' dns='' file=/etc/resolv.conf
  read -r gateway device < <(ip -4 route show default 2>/dev/null |
    awk 'NR == 1 { for (i = 1; i < NF; i++) { if ($i == "via") via = $(i + 1); if ($i == "dev") dev = $(i + 1) }; print (via ? via : "-"), dev }')
  if [[ -n $device ]]; then
    address=$(ip -4 -o addr show dev "$device" scope global 2>/dev/null | awk 'NR == 1 { print $4 }')
    mac=$(cat "/sys/class/net/$device/address" 2>/dev/null)
  fi
  if [[ -n $gateway && $gateway != - ]]; then
    gateway="$gateway $(reachable ping -c 1 -W 2 "$gateway")"
  fi
  # systemd-resolved 的 stub 位址不是真正的 DNS
  [[ ! -r /run/systemd/resolve/resolv.conf ]] || file=/run/systemd/resolve/resolv.conf
  dns=$(awk '$1 == "nameserver" { print $2; exit }' "$file" 2>/dev/null)
  if [[ -n $dns ]]; then
    dns="$dns $(reachable dig +time=2 +tries=1 "@$dns" . NS)"
  fi
  lines+=('Network')
  field Interface "$device"
  field IPv4 "$address"
  field MAC "$mac"
  field Gateway "$gateway"
  field DNS "$dns"
}

# 讀取自訂內容並印出目前這一頁；$1 是剩餘的行數
collect_custom() {
  local file line rows=$(($1 - 1)) pages
  local -a custom=()
  for file in /mks/dialog/*.info; do
    [[ -f $file ]] || continue
    while IFS= read -r line || [[ -n $line ]]; do
      line=${line//$'\t'/    }
      custom+=("  ${line//[[:cntrl:]]/}")
    done <"$file"
  done
  ((${#custom[@]} > 0 && rows > 0)) || return
  pages=$(((${#custom[@]} + rows - 1) / rows))
  page=$((page % pages))
  lines+=("Custom ($((page + 1))/$pages)" "${custom[@]:page*rows:rows}")
  page=$((page + 1))
}

page=0
cpu_busy=0
cpu_total=0
sample_cpu
sleep 1
# 隱藏游標並關閉 console 的自動黑屏
printf '\033[?25l\033[9;0]'
while true; do
  size=$(stty size 2>/dev/null)
  rows=${size% *}
  columns=${size#* }
  ((rows > 0 && columns > 0)) 2>/dev/null || rows=25 columns=80
  lines=('  Micro Kube System' '')
  collect_system
  lines+=('')
  collect_network
  lines+=('')
  # 最後一行不使用，避免畫面捲動
  collect_custom $((rows - 1 - ${#lines[@]}))
  # 先準備好全部內容才清除畫面，減少閃爍
  output=
  for line in "${lines[@]:0:rows-1}"; do
    output+="${line:0:columns-1}"$'\n'
  done
  printf '\033[H\033[2J%s' "$output"
  sleep "$interval"
done
EOF
}
