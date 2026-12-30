# shellcheck shell=bash
# 直接下載的桌面軟體。在 lib/common.sh 與 lib/system.sh 之後載入，不單獨執行。
#
# 本檔的公開函式（provision_desktop_app_version 除外）不可放在條件式或 || 左邊呼叫，set -e 才有效。

# 唯一定義固定版本的地方，每個軟體一行：<名稱>|<版本>|<SHA-256>|<網址>。
# 校驗碼是下載後量測的值
_provision_desktop_apps='
intellij-idea|2026.3.2|e30fbeb02124debc3018b68ab1b272943e8ccbd48e5ac466d0bfefca190717b5|https://github.com/JetBrains/intellij-community/releases/download/idea%2F2026.3.2/idea-2026.3.2.tar.gz
lxgw-wenkai-tc|1.530|a260a92bd11f4d066facda4f94654f59b8027874cf10a2d168c7795d6d34bb99|https://github.com/lxgw/LxgwWenkaiTC/releases/download/v1.530/lxgw-wenkai-tc-v1.530.tar.gz
'

# 只有單元測試會改成別的目錄
_provision_desktop_app_opt=/opt
_provision_desktop_app_fonts=/usr/local/share/fonts
_provision_desktop_app_applications=/usr/local/share/applications

# 只取 JSON 最外層的 "version" 字串；目標機器沒有 jq。
# 依序切出字串與標點，previous 與 before 是前兩個，depth 是巢狀的層數
# shellcheck disable=SC2016 # 內容是 awk
_provision_desktop_app_json='
{
  rest = $0
  while (match(rest, /"[^"\\]*(\\.[^"\\]*)*"|[][{}:,]/)) {
    token = substr(rest, RSTART, RLENGTH)
    rest = substr(rest, RSTART + RLENGTH)
    if (token == "{" || token == "[") depth++
    else if (token == "}" || token == "]") depth--
    else if (depth == 1 && before == "\"version\"" && previous == ":" && substr(token, 1, 1) == "\"") {
      print substr(token, 2, length(token) - 2)
      exit
    }
    before = previous
    previous = token
  }
}'

# 設定 app_version、app_sum 與 app_url；呼叫的函式把它們宣告為 local
_provision_desktop_app_read() {
  local name
  while IFS='|' read -r name app_version app_sum app_url; do
    [[ -z $name || $name != "$1" ]] || return 0
  done <<<"$_provision_desktop_apps"
  provision_die "不認得的軟體：$1"
}

# 印出軟體的安裝目錄
_provision_desktop_app_path() {
  case $1 in
  intellij-idea | postman) echo "$_provision_desktop_app_opt/$1" ;;
  lxgw-wenkai-tc) echo "$_provision_desktop_app_fonts/$1" ;;
  *) provision_die "不認得的軟體：$1" ;;
  esac
}

# _provision_desktop_app_probe <名稱> <目錄>：印出目錄內的版本；讀不出時印「無法判斷」
_provision_desktop_app_probe() {
  local value pattern='^[0-9][0-9A-Za-z.+-]*$'
  case $1 in
  intellij-idea) value=$(awk "$_provision_desktop_app_json" "$2/product-info.json" 2>/dev/null) || value= ;;
  postman) value=$(awk "$_provision_desktop_app_json" "$2/app/resources/app/package.json" 2>/dev/null) || value= ;;
  lxgw-wenkai-tc) value=$(cat "$2/VERSION" 2>/dev/null) || value= ;;
  esac
  [[ $value =~ $pattern ]] || value=無法判斷
  printf '%s\n' "$value"
}

# provision_desktop_app_version <名稱>：印出目前安裝的版本；沒有安裝時沒有輸出
provision_desktop_app_version() {
  local target
  target=$(_provision_desktop_app_path "$1") || exit 1
  [[ ! -e $target && ! -L $target ]] || _provision_desktop_app_probe "$1" "$target"
}

# provision_desktop_app_download <網址> <檔案> [SHA-256]：下載；有校驗碼時比對，失敗時不留下檔案
provision_desktop_app_download() {
  local url=$1 file=$2 sum=${3:-} actual
  provision_install curl ca-certificates || exit 1
  if ! curl -fsSL --retry 3 --connect-timeout 30 -o "$file" "$url"; then
    rm -f "$file"
    provision_die "下載失敗：$url"
  fi
  [[ -n $sum ]] || return 0
  actual=$(sha256sum <"$file")
  actual=${actual%% *}
  if [[ $actual != "$sum" ]]; then
    rm -f "$file"
    provision_die "$url 的校驗碼不符：預期 $sum，實際 $actual"
  fi
}

# 印出路徑以下的項目數；不存在時是 0
_provision_desktop_app_count() {
  find "$1" 2>/dev/null | wc -l
}

# _provision_desktop_app_restore <位置> <備份> <原本的項目數> <已移開>：還原舊的；原本沒有時移除新的
_provision_desktop_app_restore() {
  if [[ $3 == 0 ]]; then
    rm -rf "$1"
    # 在 trap 內執行時，沒有寫結束碼的 return 會回傳進入 trap 之前的結果
    return "$?"
  fi
  # 不能直接改名時（例如 overlayfs），mv 會先複製再刪除。還沒移開而項目一個不少，表示原本的仍完整；
  # 少了就表示已開始刪除，備份才是完整的
  [[ -n $4 || $(_provision_desktop_app_count "$1") != "$3" ]] || return 0
  [[ -e $2 || -L $2 ]] || return 1
  rm -rf "$1" && mv "$2" "$1"
}

# 在子 shell 執行，失敗或中斷時還原舊的並刪除暫存目錄。
# 呼叫端以 || 接續，set -e 在這裡無效，所以每一步都自己檢查
_provision_desktop_app_swap() (
  new=$1 target=$2 work='' placing='' count=0 moved=''

  # shellcheck disable=SC2329 # 由 trap 呼叫
  cleanup() {
    trap '' HUP INT TERM
    if [[ -n $placing ]] && ! _provision_desktop_app_restore "$target" "$work/old" "$count" "$moved"; then
      printf '錯誤：%s\n' "無法還原原本的 $target，內容留在 $work" >&2
    else
      rm -rf ${work:+"$work"}
    fi
  }

  [[ -d $new ]] || provision_die "找不到準備好的目錄：$new"
  trap cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # 備份與目的地在同一個目錄，才能以改名移開
  work=$(mktemp -d "${target%/*}/.provision.XXXXXX") || provision_die "無法建立暫存目錄"
  # 先記下原本的狀態，之後的任何失敗才知道要還原什麼
  count=$(_provision_desktop_app_count "$target")
  placing=1
  if [[ $count != 0 ]]; then
    mv "$target" "$work/old" || provision_die "無法移開 $target"
    moved=1
  fi
  mv "$new" "$target" || provision_die "無法放入 $target"
  placing=''
)

# provision_desktop_app_replace <準備好的目錄> <目的地>：兩者 MUST 在同一個檔案系統。
# 換上新的之後刪除舊的；失敗或中斷時還原
provision_desktop_app_replace() {
  _provision_desktop_app_swap "$1" "$2" || exit 1
  # shellcheck disable=SC2034 # 由載入的腳本使用
  PROVISION_CHANGED=1
}

# _provision_desktop_app_fetch <名稱> <安裝目錄>：下載、比對、解壓並取代。
# 暫存目錄與目的地在同一個目錄；不論成敗或中斷都清除
_provision_desktop_app_fetch() (
  name=$1 target=$2 work=''
  _provision_desktop_app_read "$name"

  # shellcheck disable=SC2329 # 由 trap 呼叫
  cleanup() {
    trap '' HUP INT TERM
    rm -rf ${work:+"$work"}
  }

  umask 022
  mkdir -p "${target%/*}" || provision_die "無法建立安裝 $name 的目錄"
  trap cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  work=$(mktemp -d "${target%/*}/.provision.XXXXXX") || provision_die "無法建立暫存目錄"

  provision_desktop_app_download "$app_url" "$work/download" "$app_sum"
  provision_install tar gzip || exit 1
  # 擁有者是執行者（root）；壓縮檔內的權限不一定讓其他使用者可用
  if ! mkdir "$work/new" ||
    ! tar -xzf "$work/download" -C "$work/new" --strip-components=1 --no-same-owner </dev/null ||
    ! chmod -R u+rwX,go+rX,go-w,ug-s "$work/new"; then
    provision_die "無法解開 $name"
  fi
  # 壓縮檔很大，先刪除以節省空間
  rm -f "$work/download"

  if [[ $name == lxgw-wenkai-tc ]]; then
    compgen -G "$work/new/*.ttf" >/dev/null || provision_die "下載的 $name 沒有字型檔"
    printf '%s\n' "$app_version" >"$work/new/VERSION" || provision_die "無法寫入 $name 的版本"
  fi
  version=$(_provision_desktop_app_probe "$name" "$work/new")
  [[ $version == "$app_version" ]] || provision_die "下載的 $name 版本是 $version，不是 $app_version"
  _provision_desktop_app_swap "$work/new" "$target" || exit 1
)

# provision_desktop_app_install <名稱>：安裝固定版本的表內的軟體並印出結果；PROVISION_CHANGED 為 1 或 0
# shellcheck disable=SC2034 # PROVISION_CHANGED 由載入的腳本使用
provision_desktop_app_install() {
  local app_version app_sum app_url target current installed
  _provision_desktop_app_read "$1"
  target=$(_provision_desktop_app_path "$1")
  current=$(provision_desktop_app_version "$1")
  if [[ $current == "$app_version" ]]; then
    provision_skip "$1 已是 $app_version"
    PROVISION_CHANGED=0
    return
  fi

  _provision_desktop_app_fetch "$1" "$target" || exit 1
  if [[ $1 == lxgw-wenkai-tc ]] && command -v fc-cache >/dev/null; then
    fc-cache -f "$target" || provision_die "無法更新 $1 的字型快取"
  fi
  installed=$(provision_desktop_app_version "$1")
  [[ $installed == "$app_version" ]] ||
    provision_die "安裝後的 $1 版本是 ${installed:-沒有安裝}，不是 $app_version"
  if [[ -n $current ]]; then
    provision_ok "$1 已由 $current 換成 $app_version"
  else
    provision_ok "已安裝 $1 $app_version"
  fi
  PROVISION_CHANGED=1
}

# provision_desktop_app_menu <檔名>：寫入選單項目，內容取自標準輸入。不要放在管線的後段
provision_desktop_app_menu() {
  [[ -n $1 && $1 != */* ]] || provision_die "選單項目必須是檔名：$1"
  provision_write_file "$_provision_desktop_app_applications/$1" 644
}
