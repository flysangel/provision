#!/bin/sh
# provision 的共用入口：檢查平台、補裝前置、決定版本，再執行指定的腳本。
# 必須能以 BusyBox ash、dash 與 bash 執行。
set -eu

# 支援的系統版本；與 tools/platforms.json 一致
SUPPORTED_PLATFORMS="alpine-3.25 ubuntu-22.04 ubuntu-24.04 ubuntu-26.04"

RELEASE_URL=${PROVISION_RELEASE_URL:-https://github.com/flysangel/provision/releases}
RAW_URL=${PROVISION_RAW_URL:-https://raw.githubusercontent.com/flysangel/provision}

usage() {
  cat <<'EOF'
用法：
  sh run.sh [-v <版本>] <發行版>/<名稱>.sh [腳本參數...]
  sh run.sh [-v <版本>] download <alpine|ubuntu> [--force]
  sh run.sh --help

  -v <版本>  X.Y.Z 或 vX.Y.Z；也可用環境變數 PROVISION_VERSION。
             沒有指定時使用最新的已發佈版本。
  --force    只用於 download，覆蓋有修改的舊複本。
EOF
}

# die <結束碼> <訊息>
die() {
  printf '錯誤：%s\n' "$2" >&2
  exit "$1"
}

usage_error() {
  printf '錯誤：%s\n' "$1" >&2
  usage >&2
  exit 2
}

# 確認是 <發行版>/<名稱>.sh，並設定 distro；錯誤訊息不印出輸入，避免帶出誤植的參數
check_script_path() {
  case $1 in
  alpine/*.sh | ubuntu/*.sh) ;;
  *) usage_error "腳本必須是 alpine/<名稱>.sh 或 ubuntu/<名稱>.sh" ;;
  esac
  distro=${1%%/*}
  script_name=${1#*/}
  script_name=${script_name%.sh}
  case $script_name in
  '' | -* | *[!a-z0-9-]*) usage_error "腳本名稱只能包含小寫英數字與連字號" ;;
  esac
}

# 印出去掉 v 的版本；格式不符時回傳 1
normalize_version() {
  version_text=${1#v}
  case $version_text in
  *[!0-9.]* | .* | *. | *..* | *.*.*.*) return 1 ;;
  *.*.*) ;;
  *) return 1 ;;
  esac
  case .$version_text in
  *.0[0-9]*) return 1 ;;
  esac
  printf '%s\n' "$version_text"
}

check_platform() {
  os_release=${PROVISION_OS_RELEASE:-/etc/os-release}
  [ -r "$os_release" ] || die 3 "無法讀取 $os_release，不能確認系統版本"
  # 在子 shell 讀取，不影響這裡的變數
  # shellcheck disable=SC1090
  system=$(
    ID='' VERSION_ID=''
    . "$os_release"
    printf '%s %s\n' "$ID" "$VERSION_ID"
  )
  system_id=${system%% *}
  system_version=${system#* }
  if [ "$system_id" = alpine ]; then
    # 3.25.1 屬於 3.25
    case $system_version in
    *.*.*) system_version=${system_version%.*} ;;
    esac
  fi
  case " $SUPPORTED_PLATFORMS " in
  *" $system_id-$system_version "*) ;;
  *) die 3 "不支援的系統版本：$system；支援 $SUPPORTED_PLATFORMS" ;;
  esac
  machine=$(uname -m)
  [ "$machine" = x86_64 ] || die 3 "不支援的處理器架構：$machine；只支援 x86_64"
  [ "$system_id" = "$distro" ] || die 3 "$distro 的腳本不能在 $system_id 執行"
}

install_prerequisites() {
  if command -v bash >/dev/null && command -v curl >/dev/null && [ -s /etc/ssl/certs/ca-certificates.crt ]; then
    return
  fi
  [ "$(id -u)" = 0 ] || die 4 "缺少 bash、curl 或 CA 憑證，需要以 root 執行才能補裝"
  echo "補裝 bash、curl 與 CA 憑證" >&2
  if [ "$distro" = alpine ]; then
    apk add --no-cache bash curl ca-certificates >&2 || die 4 "補裝前置失敗"
  else
    apt-get update >&2 || die 4 "更新套件清單失敗"
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      bash curl ca-certificates >&2 || die 4 "補裝前置失敗"
  fi
}

# download <網址> <檔案>
download() {
  curl -fsSL --retry 3 --connect-timeout 30 -o "$2" "$1"
}

# 依 -v、PROVISION_VERSION 或最新的發佈版決定 version 與 source
decide_version() {
  if [ -n "$requested" ]; then
    version=$requested
    source=指定
  else
    latest_url=$(curl -fsSL --retry 3 --connect-timeout 30 -o /dev/null -w '%{url_effective}' "$RELEASE_URL/latest") ||
      die 4 "無法得知最新的已發佈版本"
    case $latest_url in
    */releases/tag/v*) ;;
    *) die 4 "無法得知最新的已發佈版本" ;;
    esac
    version=$(normalize_version "${latest_url##*/}") || die 4 "無法得知最新的已發佈版本"
    source=自動選
  fi
}

# 取得檔案到這趟的目錄並比對校驗碼；已取得的不再下載
fetch() {
  [ -f "$PROVISION_RUN_DIR/$1" ] && return
  expected=$(awk -v path="linux/$1" '$2 == path { print $1; exit }' "$PROVISION_RUN_DIR/SHA256SUMS")
  [ -n "$expected" ] || die 4 "版本 $version 沒有 $1"
  mkdir -p "$(dirname "$PROVISION_RUN_DIR/$1")"
  download "$RAW_URL/v$version/linux/$1" "$PROVISION_RUN_DIR/$1.part" || die 4 "下載失敗：$1"
  actual=$(sha256sum "$PROVISION_RUN_DIR/$1.part")
  [ "${actual%% *}" = "$expected" ] || die 4 "校驗碼不符：$1"
  mv "$PROVISION_RUN_DIR/$1.part" "$PROVISION_RUN_DIR/$1"
}

read_version() {
  {
    IFS= read -r version
    IFS= read -r source
  } <"$1/VERSION" || die 4 "$1/VERSION 的內容不完整"
}

print_version() {
  printf 'provision 版本：%s（%s）\n' "$version" "$source"
}

# 在已決定版本的目錄內執行；exec 讓腳本的結束碼原樣傳回
run_command() {
  if [ "$command" = download ]; then
    fetch lib/download.sh
    exec bash "$PROVISION_RUN_DIR/lib/download.sh" "$distro" ${force:+"$force"}
  fi
  fetch lib/common.sh
  fetch "$command"
  exec bash "$PROVISION_RUN_DIR/$command" "$@"
}

here=$(cd "$(dirname "$0")" && pwd -P)
inside_run=false
[ "${PROVISION_RUN_DIR:-}" = "$here" ] && inside_run=true

if $inside_run && [ "${1:-}" = --fetch ]; then
  # 只供 lib/download.sh 使用
  shift
  read_version "$here"
  for path; do
    fetch "$path"
  done
  exit 0
fi

# 1. 解析參數
requested=
while [ $# -gt 0 ]; do
  case $1 in
  --help | -h)
    usage
    exit 0
    ;;
  -v)
    [ $# -ge 2 ] || usage_error "-v 需要版本"
    requested=$2
    shift 2
    ;;
  -*) usage_error "不認得的選項" ;;
  *) break ;;
  esac
done
[ $# -gt 0 ] || usage_error "沒有指定腳本"
command=$1
shift
force=
if [ "$command" = download ]; then
  distro=${1:-}
  case $distro in
  alpine | ubuntu) shift ;;
  *) usage_error "download 需要 alpine 或 ubuntu" ;;
  esac
  if [ "${1:-}" = --force ]; then
    force=--force
    shift
  fi
  [ $# -eq 0 ] || usage_error "download 有多餘的參數"
else
  check_script_path "$command"
fi
if ! $inside_run; then
  requested=${requested:-${PROVISION_VERSION:-}}
  if [ -n "$requested" ]; then
    requested=$(normalize_version "$requested") || die 2 "版本格式必須是 X.Y.Z 或 vX.Y.Z"
  fi
fi

# 2. 檢查平台；到這裡為止不改動系統
check_platform

# 3. 補裝前置
install_prerequisites

# 同一趟的後續步驟：版本已決定，不再印出
if $inside_run; then
  read_version "$here"
  run_command "$@"
fi

# 4. 決定版本
version=
if [ -f "$here/VERSION" ] && [ -f "$here/SHA256SUMS" ] && [ -f "$here/lib/common.sh" ]; then
  # 在下載的整組內
  read_version "$here"
  if [ -n "$requested" ] && [ "$requested" != "$version" ]; then
    die 2 "這一組是版本 $version，與指定的 $requested 不同"
  fi
  if [ "$command" != download ]; then
    print_version
    export PROVISION_RUN_DIR="$here"
    run_command "$@"
  fi
else
  decide_version
fi

run_dir=$(mktemp -d)
trap 'rm -rf "$run_dir"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
PROVISION_RUN_DIR=$(cd "$run_dir" && pwd -P)
export PROVISION_RUN_DIR
download "$RELEASE_URL/download/v$version/SHA256SUMS" "$PROVISION_RUN_DIR/SHA256SUMS" ||
  die 4 "版本 $version 不存在或無法下載"
printf '%s\n%s\n' "$version" "$source" >"$PROVISION_RUN_DIR/VERSION"
print_version

# 5. 交給該版的 run.sh
fetch run.sh
if [ "$command" = download ]; then
  set -- "$distro" ${force:+"$force"}
fi
status=0
sh "$PROVISION_RUN_DIR/run.sh" "$command" "$@" || status=$?
exit "$status"
