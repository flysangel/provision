# shellcheck shell=bash
# 系統設定腳本的共用函式。在 lib/common.sh 之後載入，不單獨執行。

# 印出 none、system-container、vm 或 physical；第一個參數是根目錄前綴，只供單元測試
provision_environment() {
  local root=${1:-} variables
  if [[ ! -d $root/run/systemd/system && ! -e $root/run/openrc/softlevel ]]; then
    echo none
    return
  fi
  # 容器內也看得到主機的 hypervisor 旗標，所以先判斷容器
  variables=$({ tr '\0' '\n' <"$root/proc/1/environ"; } 2>/dev/null) || variables=
  if [[ $'\n'$variables == *$'\n'container=* || -e $root/run/.containerenv || -e $root/.dockerenv ]]; then
    echo system-container
  elif grep -qw hypervisor "$root/proc/cpuinfo"; then
    echo vm
  else
    echo physical
  fi
}

# 帶入值只接受環境變數；訊息不含參數，以免印出誤植的密碼
provision_no_args() {
  [[ $# == 0 ]] || provision_die "不接受參數；要帶入的值請使用環境變數"
}

_provision_is_ip() {
  local octet='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
  [[ $1 =~ ^$octet(\.$octet){3}$ || ($1 =~ ^[0-9A-Fa-f:.]+$ && $1 == *:*:*) ]]
}

# 印出生效的值；空字串視為沒有指定，不合規則時停止。以 value=$(provision_value <名稱>) 使用。
# 全新系統可能還沒有時區資料，這時只檢查寫法，由 time.sh 安裝後再檢查一次
provision_value() {
  local name=$1 value=${!1:-} address
  local -a addresses=()
  case $name in
  PROVISION_TIMEZONE)
    value=${value:-Asia/Taipei}
    [[ $value =~ ^[A-Za-z0-9+_-]+(/[A-Za-z0-9+_-]+)*$ ]] || provision_die "$name 不是有效的時區名稱"
    if [[ -d /usr/share/zoneinfo ]]; then
      # 目錄內也有不是時區的檔案，例如 zone.tab
      [[ -f /usr/share/zoneinfo/$value && $(head -c 4 "/usr/share/zoneinfo/$value") == TZif ]] ||
        provision_die "$name 不是 /usr/share/zoneinfo 內的時區"
    fi
    ;;
  PROVISION_NTP_SERVER)
    value=${value:-tock.stdtime.gov.tw}
    [[ $value =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || _provision_is_ip "$value" ||
      provision_die "$name 必須是一個主機名稱或 IP"
    ;;
  PROVISION_APT_MIRROR)
    value=${value:-http://tw.archive.ubuntu.com/ubuntu/}
    [[ $value =~ ^https?://[A-Za-z0-9[][]A-Za-z0-9._~:/%@+-]*$ ]] ||
      provision_die "$name 必須是 http:// 或 https:// 開頭的網址，且不含空白"
    ;;
  PROVISION_DNS)
    value=${value:-168.95.1.1 8.8.8.8}
    if [[ $value != dhcp ]]; then
      [[ $value != *$'\n'* ]] || provision_die "$name 必須是以空白分隔的 IP，或 dhcp"
      read -ra addresses <<<"$value"
      ((${#addresses[@]} > 0)) || provision_die "$name 必須是以空白分隔的 IP，或 dhcp"
      for address in "${addresses[@]}"; do
        _provision_is_ip "$address" || provision_die "$name 必須是以空白分隔的 IP，或 dhcp"
      done
      value=${addresses[*]}
    fi
    ;;
  PROVISION_WAIT_TIMEOUT)
    value=${value:-600}
    [[ $value =~ ^[1-9][0-9]{0,8}$ ]] || provision_die "$name 必須是正整數秒數"
    ;;
  *) provision_die "不認得的變數：$name" ;;
  esac
  printf '%s\n' "$value"
}

_provision_is_installed() {
  if [[ -f /etc/alpine-release ]]; then
    apk info -e "$1" >/dev/null 2>&1
  else
    [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
  fi
}

# 非互動執行 apt-get，等待套件鎖並保留既有設定檔；第一個參數是等待鎖的秒數
provision_apt_get() {
  local timeout=$1
  shift
  # 有 TERM 但沒有終端機時，26.04 的 adduser 會因 Perl 的 taint 檢查而讓套件設定失敗
  env -u TERM DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 apt-get -q -y \
    -o DPkg::Lock::Timeout="$timeout" \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
    "$@"
}

_provision_host_keys() {
  local file
  for file in /etc/ssh/ssh_host_*; do
    [[ ! -e $file ]] || printf '%s\n' "$file"
  done
}

# 刪除不在清單（第一個參數）內的主機金鑰
_provision_remove_new_host_keys() {
  local file
  while IFS= read -r file; do
    [[ -z $file || $'\n'$1$'\n' == *$'\n'"$file"$'\n'* ]] || rm -f "$file"
  done < <(_provision_host_keys)
}

# 只安裝缺少的套件。整個函式在子 shell 執行，失敗或中斷時也會清除映像不能留下的金鑰
provision_install() (
  missing=()
  for package in "$@"; do
    _provision_is_installed "$package" || missing+=("$package")
  done
  ((${#missing[@]} > 0)) || exit 0
  timeout=$(provision_value PROVISION_WAIT_TIMEOUT) || exit 1

  if [[ $(provision_environment) == none ]]; then
    keys=$(_provision_host_keys)
    trap '_provision_remove_new_host_keys "$keys"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
  fi

  deadline=$((SECONDS + timeout))
  if [[ -f /etc/alpine-release ]]; then
    apk --wait "$timeout" add --no-cache "${missing[@]}" || provision_die "安裝套件失敗：${missing[*]}"
  else
    # 清單的鎖不適用 DPkg::Lock::Timeout，首次開機時也可能還沒有網路，所以在時限內重試
    until provision_apt_get "$timeout" -o APT::Update::Error-Mode=any update; do
      ((SECONDS + 5 < deadline)) || provision_die "更新套件清單失敗"
      sleep 5
    done
    remaining=$((deadline - SECONDS))
    provision_apt_get "$((remaining > 0 ? remaining : 1))" install --no-install-recommends "${missing[@]}" ||
      provision_die "安裝套件失敗：${missing[*]}"
  fi
  for package in "${missing[@]}"; do
    _provision_is_installed "$package" || provision_die "套件沒有安裝成功：$package"
  done
)

# provision_write_file <路徑> <權限>：內容取自標準輸入，不同才以改名取代；PROVISION_CHANGED 為 1 或 0。
# 不要放在管線的後段，否則變數留在子 shell
provision_write_file() {
  local path=$1 mode=$2 temporary
  [[ -d ${path%/*} ]] || (umask 022 && mkdir -p "${path%/*}")
  temporary=$(mktemp "${path%/*}/.provision.XXXXXX")
  cat >"$temporary"
  chmod "$mode" "$temporary"
  if [[ -f $path && ! -L $path && $(stat -c %a "$path") == "$(stat -c %a "$temporary")" ]] &&
    cmp -s "$temporary" "$path"; then
    rm -f "$temporary"
    PROVISION_CHANGED=0
  else
    mv -f "$temporary" "$path"
    # shellcheck disable=SC2034 # 由載入的腳本使用
    PROVISION_CHANGED=1
  fi
}

# 設為開機啟動並啟動，再讀回狀態
provision_service() {
  local name=$1
  if [[ $(provision_environment) == none ]]; then
    provision_skip "沒有服務管理程式，不啟動 $name"
  elif [[ -d /run/systemd/system ]]; then
    systemctl enable --now "$name"
    systemctl is-enabled --quiet "$name" || provision_die "$name 沒有設為開機啟動"
    systemctl is-active --quiet "$name" || provision_die "$name 沒有執行"
  else
    [[ -L /etc/runlevels/default/$name || -L /etc/runlevels/boot/$name ]] || rc-update add "$name" default
    rc-service --quiet "$name" status >/dev/null 2>&1 || rc-service "$name" start
    rc-service --quiet "$name" status >/dev/null 2>&1 || provision_die "$name 沒有執行"
  fi
}

# 在 cloud-init 的服務內等待 cloud-init 永遠等不到；第一個參數是根目錄前綴，只供單元測試
provision_refuse_in_cloud_init() {
  if grep -Eq '/cloud-(init|init-local|init-network|init-main|config|final)\.service(/|$)' "${1:-}/proc/self/cgroup"; then
    provision_die "不能在 cloud-init 的服務內執行，請改用 systemd-run --no-block 另開服務"
  fi
}
