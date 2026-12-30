# shellcheck shell=bash
# 固定版本的開發工具。在 lib/system.sh 之後載入，不單獨執行。

# 唯一定義版本的地方，每個工具一行：<工具>|<版本>|<SHA-256>|<網址>。
# 校驗碼是下載後量測的值
_provision_dev_tools='
go-task|3.55.0|82ed42072d958476ee5da1619366bcc6bff06cc567eb1403e83be3b03a21dd03|https://github.com/go-task/task/releases/download/v3.55.0/task_linux_amd64.tar.gz
gemini-cli|0.74.1|7d3c358a993cb526c96e18d50cbea5428f192f927dd349d5af9fde592ff3771b|https://github.com/google-gemini/gemini-cli/releases/download/v0.74.1/gemini-cli-bundle.zip
go|1.27.5|174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91|https://go.dev/dl/go1.27.5.linux-amd64.tar.gz
'

# 只有單元測試會改成別的目錄
_provision_dev_tool_prefix=/usr/local

# bin/gemini 的內容；相對連結
_provision_gemini_link=../lib/gemini-cli/gemini.js

# 設定 tool_version、tool_sum 與 tool_url；呼叫的函式把它們宣告為 local
_provision_dev_tool_read() {
  local name
  while IFS='|' read -r name tool_version tool_sum tool_url; do
    [[ $name != "$1" ]] || return 0
  done <<<"$_provision_dev_tools"
  provision_die "不認得的工具：$1"
}

# 印出工具的安裝位置：單一執行檔或整個目錄
_provision_dev_tool_path() {
  case $1 in
  go-task) echo "$_provision_dev_tool_prefix/bin/task" ;;
  gemini-cli) echo "$_provision_dev_tool_prefix/lib/gemini-cli" ;;
  go) echo "$_provision_dev_tool_prefix/go" ;;
  *) provision_die "不認得的工具：$1" ;;
  esac
}

# 路徑存在，或是失效的連結
_provision_dev_tool_exists() {
  [[ -e $1 || -L $1 ]]
}

# 印出文字中的第一個版本；沒有時印出「無法判斷」。舊的 Go 可能只有兩段版本
_provision_dev_tool_parse() {
  local pattern='[0-9]+\.[0-9]+(\.[0-9]+)?(-[0-9A-Za-z.]+)?'
  if [[ $1 =~ $pattern ]]; then
    printf '%s\n' "${BASH_REMATCH[0]}"
  else
    echo 無法判斷
  fi
}

# _provision_dev_tool_probe <工具> <安裝位置>：以工具自己的命令印出版本
_provision_dev_tool_probe() {
  local program=$2 argument=--version output home
  case $1 in
  gemini-cli) [[ ! -d $2 ]] || program=$2/gemini.js ;;
  go) program=$2/bin/go argument=version ;;
  esac
  # 查版本時也會寫入家目錄，所以使用暫時的；go 另外不可依目前目錄的 go.mod 改用別的版本
  home=$(mktemp -d)
  output=$(cd / && HOME=$home GOTOOLCHAIN=local timeout 60 "$program" "$argument" </dev/null 2>/dev/null) || output=
  rm -rf "$home"
  _provision_dev_tool_parse "$output"
}

# 執行 npm；快取與紀錄放在暫時的目錄，不留在 root 的家目錄
_provision_dev_tool_npm() {
  local cache status=0
  cache=$(mktemp -d)
  (cd / && npm_config_cache=$cache npm_config_update_notifier=false npm "$@" </dev/null) || status=$?
  rm -rf "$cache"
  return "$status"
}

# 每行印出一個以 npm 全域安裝的 gemini-cli 目錄；沒有 npm 或沒有安裝時沒有輸出。
# Ubuntu 的 npm 裝在 /usr/local，NodeSource 的裝在 /usr，換過 npm 後目前的 npm 只看得到自己的那一份
_provision_gemini_packages() {
  local current root
  command -v npm >/dev/null || return 0
  current=$(_provision_dev_tool_npm root -g 2>/dev/null) || return 0
  for root in "$current" "$_provision_dev_tool_prefix/lib/node_modules"; do
    ! _provision_dev_tool_exists "$root/@google/gemini-cli" || printf '%s\n' "$root/@google/gemini-cli"
  done | awk '!seen[$0]++'
}

# provision_dev_tool_version <工具>：印出目前的版本；沒有安裝時沒有輸出
provision_dev_tool_version() {
  local target package text pattern='"version"[[:space:]]*:[[:space:]]*"([^"]*)"'
  target=$(_provision_dev_tool_path "$1") || exit 1
  if _provision_dev_tool_exists "$target"; then
    _provision_dev_tool_probe "$1" "$target"
  elif [[ $1 == gemini-cli ]]; then
    package=$(_provision_gemini_packages)
    package=${package%%$'\n'*}
    if [[ -n $package ]]; then
      text=$(cat "$package/package.json" 2>/dev/null) || text=
      [[ $text =~ $pattern ]] || text=
      _provision_dev_tool_parse "${text:+${BASH_REMATCH[1]}}"
    elif _provision_dev_tool_exists "$_provision_dev_tool_prefix/bin/gemini"; then
      _provision_dev_tool_probe "$1" "$_provision_dev_tool_prefix/bin/gemini"
    fi
  fi
}

# _provision_dev_tool_download <工具> <檔案>：下載並比對校驗碼
_provision_dev_tool_download() {
  local tool_version tool_sum tool_url actual
  _provision_dev_tool_read "$1"
  curl -fsSL --retry 3 --connect-timeout 30 -o "$2" "$tool_url" || provision_die "下載 $1 $tool_version 失敗"
  actual=$(sha256sum <"$2")
  [[ ${actual%% *} == "$tool_sum" ]] ||
    provision_die "$1 $tool_version 的校驗碼不符：預期 $tool_sum，實際 ${actual%% *}"
}

# _provision_dev_tool_unpack <工具> <壓縮檔> <暫存目錄>：解開為 <暫存目錄>/new。選項都是 BusyBox 也有的
_provision_dev_tool_unpack() {
  case $1 in
  go-task)
    tar -xzOf "$2" task >"$3/new" && chmod 755 "$3/new"
    ;;
  gemini-cli)
    # 一般使用者也要能讀取；壓縮檔內的權限不一定可用
    mkdir "$3/new" && unzip -q "$2" -d "$3/new" </dev/null &&
      chmod -R u+rwX,go+rX,go-w "$3/new" && chmod 755 "$3/new/gemini.js"
    ;;
  go)
    mkdir "$3/unpack" && tar -xzof "$2" -C "$3/unpack" && mv "$3/unpack/go" "$3/new" && chmod 755 "$3/new"
    ;;
  esac || provision_die "無法解開 $1"
}

# 印出路徑以下的項目數；不存在時是 0
_provision_dev_tool_count() {
  find "$1" 2>/dev/null | wc -l
}

# _provision_dev_tool_restore <位置> <備份> <原本的項目數> <已移開>：還原舊的；原本沒有時移除新的
_provision_dev_tool_restore() {
  if [[ $3 == 0 ]]; then
    rm -rf "$1"
    # 在 trap 內執行時，沒有寫結束碼的 return 會回傳進入 trap 之前的結果
    return "$?"
  fi
  # 不能直接改名時（例如 overlayfs），mv 會先複製再刪除。還沒移開而項目一個不少，表示原本的仍完整；
  # 少了就表示已開始刪除，備份才是完整的
  [[ -n $4 || $(_provision_dev_tool_count "$1") != "$3" ]] || return 0
  _provision_dev_tool_exists "$2" || return 1
  rm -rf "$1" && mv "$2" "$1"
}

# _provision_dev_tool_replace <工具> <full 或 link> <npm 的套件目錄，每行一個，可為空>
# link 只處理 gemini-cli 的連結與 npm 的那一份。在子 shell 執行，失敗或中斷時還原舊的並刪除暫存檔。
# 呼叫端以 || 接續，set -e 在這裡無效，所以每一步都自己檢查
_provision_dev_tool_replace() (
  tool=$1 mode=$2 packages=$3
  _provision_dev_tool_read "$tool"
  target=$(_provision_dev_tool_path "$tool") || exit 1
  link=$_provision_dev_tool_prefix/bin/gemini
  work='' link_work='' placing='' target_count=0 target_moved='' link_count=0 link_moved='' finished='' uninstalled=''

  # shellcheck disable=SC2329 # 由 trap 呼叫
  cleanup() {
    local failed=
    trap '' HUP INT TERM
    if [[ -n $placing ]]; then
      if [[ $mode == full ]]; then
        _provision_dev_tool_restore "$target" "$work/old" "$target_count" "$target_moved" || failed=1
      fi
      if [[ -n $link_work ]]; then
        _provision_dev_tool_restore "$link" "$link_work/old" "$link_count" "$link_moved" || failed=1
      fi
    fi
    if [[ -z $finished && -n $uninstalled ]]; then
      printf '錯誤：%s\n' "以 npm 全域安裝的 $tool 已移除，但沒有放入新的；請重新執行" >&2
    fi
    if [[ -n $failed ]]; then
      printf '錯誤：%s\n' "無法還原原本的 $tool，內容留在 $work $link_work" >&2
    else
      rm -rf ${work:+"$work"} ${link_work:+"$link_work"}
    fi
  }

  umask 022
  mkdir -p "${target%/*}" "${link%/*}" || provision_die "無法建立安裝 $tool 的目錄"
  if [[ $tool == go-task && -d $target ]]; then
    provision_die "$target 是目錄"
  fi
  if [[ $tool == gemini-cli && -d $link && ! -L $link ]]; then
    provision_die "$link 是目錄"
  fi

  trap cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # 暫存目錄與目的地在同一個目錄，才能以改名放入
  work=$(mktemp -d "${target%/*}/.provision.XXXXXX") || provision_die "無法建立暫存目錄"
  if [[ $tool == gemini-cli ]]; then
    link_work=$(mktemp -d "${link%/*}/.provision.XXXXXX") || provision_die "無法建立暫存目錄"
  fi

  if [[ $mode == full ]]; then
    _provision_dev_tool_download "$tool" "$work/download"
    _provision_dev_tool_unpack "$tool" "$work/download" "$work"
    version=$(_provision_dev_tool_probe "$tool" "$work/new")
    [[ $version == "$tool_version" ]] || provision_die "下載的 $tool 版本是 $version，不是 $tool_version"
  fi

  if [[ $tool == go-task ]]; then
    mv -f "$work/new" "$target" || provision_die "無法放入 $target"
    exit 0
  fi

  # 先記下原本的狀態，之後的任何失敗才知道要還原什麼
  target_count=$(_provision_dev_tool_count "$target")
  if [[ $tool == gemini-cli ]]; then
    link_count=$(_provision_dev_tool_count "$link")
  fi
  if [[ -n $packages ]]; then
    while IFS= read -r package; do
      _provision_dev_tool_npm uninstall -g --prefix "${package%/lib/node_modules/*}" @google/gemini-cli >/dev/null ||
        provision_die "以 npm 移除舊的 $tool 失敗：$package"
      ! _provision_dev_tool_exists "$package" || provision_die "npm 沒有移除 $package"
      uninstalled=1
    done <<<"$packages"
    # npm 可能一併移除了它自己的連結；那個連結不必還原
    link_count=$(_provision_dev_tool_count "$link")
  fi

  placing=1
  if [[ $mode == full ]]; then
    if [[ $target_count != 0 ]]; then
      mv "$target" "$work/old" || provision_die "無法移開 $target"
      target_moved=1
    fi
    mv "$work/new" "$target" || provision_die "無法放入 $target"
  fi
  if [[ $tool == gemini-cli ]]; then
    if [[ $link_count != 0 ]]; then
      mv "$link" "$link_work/old" || provision_die "無法移開 $link"
      link_moved=1
    fi
    ln -s "$_provision_gemini_link" "$link" || provision_die "無法建立 $link"
    version=$(_provision_dev_tool_probe "$tool" "$link")
  else
    version=$(_provision_dev_tool_probe "$tool" "$target")
  fi
  # 刪除舊的之前讀回，不對時仍能還原
  [[ $version == "$tool_version" ]] || provision_die "安裝後的 $tool 版本是 $version，不是 $tool_version"
  placing='' finished=1
)

# provision_dev_tool_install <工具>：安裝並印出結果；PROVISION_CHANGED 為 1 或 0
provision_dev_tool_install() {
  local tool_version tool_sum tool_url current installed packages='' mode=full target link
  _provision_dev_tool_read "$1"
  target=$(_provision_dev_tool_path "$1")
  link=$_provision_dev_tool_prefix/bin/gemini
  current=$(provision_dev_tool_version "$1")
  if [[ $1 == gemini-cli ]]; then
    packages=$(_provision_gemini_packages)
  fi

  if [[ $current == "$tool_version" ]]; then
    if [[ $1 != gemini-cli ]] ||
      [[ -d $target && -z $packages && -L $link && $(readlink "$link") == "$_provision_gemini_link" ]]; then
      provision_skip "$1 已是 $tool_version"
      PROVISION_CHANGED=0
      return
    fi
    # 以 npm 安裝的同一版不是這裡的安裝，仍要換掉；目錄正確時只處理連結與多出的那一份
    [[ ! -d $target ]] || mode='link'
  fi

  _provision_dev_tool_replace "$1" "$mode" "$packages" || exit 1
  installed=$(provision_dev_tool_version "$1")
  [[ $installed == "$tool_version" ]] ||
    provision_die "安裝後的 $1 版本是 ${installed:-沒有安裝}，不是 $tool_version"
  if [[ $mode == link && -n $packages ]]; then
    provision_ok "已移除以 npm 全域安裝的 $1，保留 $target 的 $tool_version"
  elif [[ $mode == link ]]; then
    provision_ok "$1 已是 $tool_version，已修復連結 $link"
  elif [[ -n $current ]]; then
    provision_ok "$1 已由 $current 換成 $tool_version"
  else
    provision_ok "已安裝 $1 $tool_version"
  fi
  # shellcheck disable=SC2034 # 由載入的腳本使用
  PROVISION_CHANGED=1
}
