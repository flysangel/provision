# shellcheck shell=bash
# 使用者的預設設定。在 lib/common.sh 之後載入，不單獨執行。
#
# 腳本以 root 執行，但家目錄由使用者自己控制，所以寫入與刪除都以該使用者的身分執行，
# 才不會經由家目錄內的符號連結改到別的檔案。

# 檢查 PROVISION_RESET_SETTINGS；空字串視為沒有指定。在改動系統之前呼叫
provision_user_settings_check() {
  [[ -z ${PROVISION_RESET_SETTINGS:-} || $PROVISION_RESET_SETTINGS == yes ]] ||
    provision_die "PROVISION_RESET_SETTINGS 只接受 yes"
}

# 印出對象使用者，每行一個 <使用者>:<UID>:<家目錄>；第一個參數是根目錄前綴，只供單元測試
_provision_user_homes() {
  local root=${1:-} list user uid home
  list=$(getent passwd) || provision_die "無法讀取使用者清單"
  while IFS=: read -r user _ uid _ _ home _; do
    [[ $home == /home/?* && -d $root$home ]] || continue
    ((uid >= 1000 && uid <= 59999)) || continue
    printf '%s:%s:%s\n' "$user" "$uid" "$root$home"
  done <<<"$list"
}

# 印出執行中的程序，每行一個 <UID> <名稱>；第一個參數是根目錄前綴，只供單元測試。
# 直接讀 /proc，因為最小安裝沒有 pgrep
_provision_user_processes() {
  local file key value name uid
  for file in "${1:-}"/proc/[0-9]*/status; do
    name='' uid=''
    # 程序可能在讀取前就結束
    {
      while IFS=$'\t' read -r key value _; do
        case $key in
        Name:) name=$value ;;
        State:) [[ $value != Z* ]] || break ;; # 已結束，只等父程序回收
        Uid:)
          uid=$value
          break
          ;;
        esac
      done <"$file"
    } 2>/dev/null || continue
    [[ -z $uid ]] || printf '%s %s\n' "$uid" "$name"
  done
}

# provision_user_settings_check_running <程序名稱>...：指定重設時，任一對象使用者正在執行就停止。
# 執行中的軟體會在結束時寫回舊設定。在改動系統之前呼叫
provision_user_settings_check_running() {
  local list processes user uid name running=
  [[ ${PROVISION_RESET_SETTINGS:-} == yes ]] || return 0
  list=$(_provision_user_homes) || exit 1
  processes=$(_provision_user_processes) || provision_die "無法讀取執行中的程序"
  while IFS=: read -r user uid _; do
    [[ -n $user ]] || continue
    for name in "$@"; do
      # 核心只保留名稱的前 15 個字元
      if grep -qxF -e "$uid ${name:0:15}" <<<"$processes"; then
        running+="${running:+、}$user 的 $name"
      fi
    done
  done <<<"$list"
  [[ -z $running ]] || provision_die "軟體執行中，不能重設設定：$running；請先關閉或登出再執行"
}

# provision_user_write <使用者> <路徑>：以該使用者的身分寫入，內容取自標準輸入，並建立上層目錄。
# 內容不同才以改名取代；PROVISION_CHANGED 為 1 或 0。不要放在管線的後段，否則變數留在子 shell
# shellcheck disable=SC2034 # PROVISION_CHANGED 由載入的腳本使用
provision_user_write() {
  local user=$1 path=$2 program status=0
  [[ $path == /* ]] || provision_die "必須是絕對路徑：$path"
  # shellcheck disable=SC2016 # 由使用者身分的 shell 展開
  program='
set -eu
umask 077
directory=$(dirname "$1")
mkdir -p "$directory"
temporary=$(mktemp "$directory/.provision.XXXXXX")
trap "rm -f \"\$temporary\"" EXIT
trap "exit 1" HUP INT TERM
cat >"$temporary"
if [ -f "$1" ] && [ ! -L "$1" ] && cmp -s "$temporary" "$1"; then
  exit 10
fi
mv -fT "$temporary" "$1"
'
  runuser -u "$user" -- /bin/sh -c "$program" sh "$path" || status=$?
  case $status in
  0) PROVISION_CHANGED=1 ;;
  10) PROVISION_CHANGED=0 ;; # 內容相同
  *) provision_die "無法以 $user 的身分寫入 $path" ;;
  esac
}

# _provision_user_remove <使用者> <絕對路徑>...
_provision_user_remove() {
  local user=$1
  shift
  runuser -u "$user" -- rm -rf -- "$@" </dev/null || provision_die "無法以 $user 的身分刪除 $*"
}

# provision_user_settings <組名> <寫入函式> <未完成標記或空字串> <判斷路徑>...
# 標記與判斷路徑都相對於家目錄。對每位使用者個別判斷：
#   任一判斷路徑存在，且沒有未完成標記：略過
#   指定重設：警告後移除全部判斷路徑，再寫入
#   其他：寫入
# 寫入函式的參數是 <使用者> <家目錄>，變數要宣告為 local，失敗時以 provision_die 說明原因。
# 它中途失敗時判斷路徑可能已存在，重跑會略過；要寫入多個檔案的組應指定未完成標記，重跑時才會繼續。
# shellcheck disable=SC2034 # PROVISION_CHANGED 由載入的腳本使用
provision_user_settings() {
  local group=$1 writer=$2 marker=$3 list entry user home path status changed=0 reset=false
  local -a entries existing
  shift 3
  (($# > 0)) || provision_die "$group 沒有指定判斷路徑"
  # 這些路徑會整個刪除，寫錯時不能刪到家目錄本身或外面
  for path in "$@" ${marker:+"$marker"}; do
    [[ -n $path && $path != /* && /$path/ != */../* && /$path/ != */./* ]] ||
      provision_die "$group 的路徑必須在家目錄之內：$path"
  done
  [[ ${PROVISION_RESET_SETTINGS:-} != yes ]] || reset=true

  list=$(_provision_user_homes) || exit 1
  # 先讀完清單，寫入函式才不會讀到它
  mapfile -t entries <<<"$list"
  for entry in "${entries[@]}"; do
    [[ -n $entry ]] || continue
    IFS=: read -r user _ home <<<"$entry"
    existing=()
    for path in "$@"; do
      # 指向不存在目標的符號連結也是使用者的設定
      [[ ! -e $home/$path && ! -L $home/$path ]] || existing+=("$home/$path")
    done
    if ((${#existing[@]} > 0)) && ! $reset && [[ -z $marker || ! -e $home/$marker ]]; then
      provision_skip "$user 已有 $group 的設定，不更動"
      continue
    fi

    changed=1
    [[ -z $marker ]] || provision_user_write "$user" "$home/$marker" <<<"provision 還沒有放完 $group 的預設設定；完成後會刪除這個檔案"
    if $reset && ((${#existing[@]} > 0)); then
      printf '警告：重設 %s 的 %s 設定，將刪除全部內容：%s\n' "$user" "$group" "${existing[*]}"
      _provision_user_remove "$user" "${existing[@]}"
    fi
    # 不放在條件式內，寫入函式內的 set -e 才有效；呼叫端已在條件式內時由下一行檢查
    "$writer" "$user" "$home"
    status=$?
    ((status == 0)) || provision_die "無法放入 $user 的 $group 預設設定"
    [[ -z $marker ]] || _provision_user_remove "$user" "$home/$marker"
  done
  # 寫入函式內的呼叫會覆寫它，所以最後才設定
  PROVISION_CHANGED=$changed
}
