#!/usr/bin/env bash
# 下載整組到目前目錄的 provision-<發行版>/。只由 run.sh 啟動：
#   bash "$PROVISION_RUN_DIR/lib/download.sh" <alpine|ubuntu> [--force]
# 只使用 GNU 與 BusyBox 都支援的選項。
set -euo pipefail

# die <結束碼> <訊息>
die() {
  printf '錯誤：%s\n' "$2" >&2
  exit "$1"
}

# 斷掉的符號連結也算存在
exists() {
  [[ -e "$1" || -L "$1" ]]
}

is_plain_file() {
  [[ -f "$1" && ! -L "$1" ]]
}

# 比對 $target 與它自己的 SHA256SUMS，結果放在 modified、missing、extra。
# 沒有 SHA256SUMS 時，全部檔案都是多出的。
check_target() {
  local line path actual
  local -a lines=() files=()
  local -A listed=()
  modified=() missing=() extra=()

  if is_plain_file "$target/SHA256SUMS"; then
    mapfile -t lines <"$target/SHA256SUMS" || die 4 "無法讀取 $target/SHA256SUMS"
    # 索引加上 /，避免空字串或特殊檔名造成錯誤
    listed["/SHA256SUMS"]=1
  fi

  for line in "${lines[@]}"; do
    [[ -n "$line" ]] || continue
    path=${line#*  }
    listed["/$path"]=1
    if ! exists "$target/$path"; then
      missing+=("$path")
    elif ! is_plain_file "$target/$path"; then
      modified+=("$path")
    else
      # 無法讀取時不能確認內容，視為修改過
      actual=$({ sha256sum <"$target/$path"; } 2>/dev/null) || actual=
      [[ "${actual%% *}" == "${line%% *}" ]] || modified+=("$path")
    fi
  done

  exists "$target" || return 0
  # find 成功才在最後加上 ok（路徑都以 $target/ 開頭，不會相同）。
  # 不用 wait "$!"：子行程先結束時，bash 偶爾會取不到它的結束碼
  mapfile -d '' -t files < <(find "$target" ! -type d -print0 && printf 'ok\0')
  [[ ${#files[@]} -gt 0 && "${files[-1]}" == ok ]] || die 4 "無法讀取 $target 的全部內容"
  unset 'files[-1]'
  for path in "${files[@]}"; do
    path=${path#"$target/"}
    [[ -n "${listed["/$path"]:-}" ]] || extra+=("$path")
  done
}

has_findings() {
  ((${#modified[@]} + ${#missing[@]} + ${#extra[@]} > 0))
}

# print_group <種類> [路徑...]；每行一個檔案，檔名內的換行以 ? 表示
print_group() {
  local label=$1 path
  shift
  [[ $# -gt 0 ]] || return 0
  printf '%s\0' "$@" | LC_ALL=C sort -z | while IFS= read -r -d '' path; do
    printf '  %s：%s\n' "$label" "${path//$'\n'/?}"
  done
}

# 舊複本有修改、缺少或多出檔案時停止
require_unmodified() {
  exists "$target" || return 0
  if [[ ! -d "$target" || -L "$target" ]]; then
    die 5 "$target 已存在但不是目錄，加上 --force 才會覆蓋"
  fi
  check_target
  has_findings || return 0
  {
    printf '錯誤：%s 有修改過或多出的檔案，加上 --force 才會覆蓋：\n' "$target"
    print_group 修改 "${modified[@]}"
    print_group 缺少 "${missing[@]}"
    print_group 多出 "${extra[@]}"
  } >&2
  exit 5
}

# install_file <來源> <目的> <權限>
install_file() {
  mkdir -p "${2%/*}" && cp "$1" "$2" && chmod "$3" "$2"
}

# 替換沒有完成時先還原，再刪除暫存資料夾；無法還原時保留舊內容
cleanup() {
  trap '' HUP INT TERM
  [[ -n "$stage" ]] || return 0
  if $swapping; then
    # new 已移走，表示 $target 是這次放入的
    if ! exists "$stage/new" && exists "$target"; then
      mv "$target" "$stage/failed" || true
    fi
    if exists "$stage/old"; then
      if exists "$target" || ! mv "$stage/old" "$target"; then
        printf '錯誤：無法還原 %s，舊內容保留在 %s/old\n' "$target" "$stage" >&2
        return 0
      fi
    fi
  fi
  rm -rf "$stage" || printf '警告：無法刪除暫存資料夾 %s\n' "$stage" >&2
}

distro=${1:-}
force=${2:-}
case $distro in
alpine | ubuntu) ;;
*) die 2 "download 需要 alpine 或 ubuntu" ;;
esac
[[ -z "$force" || "$force" == --force ]] || die 2 "download 有多餘的參數"
[[ -n "${PROVISION_RUN_DIR:-}" ]] || die 2 "請以 run.sh download 執行"

target=provision-$distro
stage=
swapping=false
modified=() missing=() extra=()
# 建立的目錄固定為 0755，不受呼叫端的 umask 影響
umask 022

# 1. 從該版的清單選出這一組的檔案
mapfile -t manifest <"$PROVISION_RUN_DIR/SHA256SUMS" || die 4 "無法讀取這個版本的 SHA256SUMS"
paths=()
sums=()
has_distro=false
for line in "${manifest[@]}"; do
  path=${line#*  }
  case $path in
  linux/run.sh | linux/lib/*) ;;
  linux/"$distro"/*) has_distro=true ;;
  *) continue ;;
  esac
  paths+=("${path#linux/}")
  sums+=("${line%% *}")
done
$has_distro || die 4 "這個版本沒有 $distro 的腳本"

# 2. 下載前先檢查舊複本
[[ -n "$force" ]] || require_unmodified

# 3. 在同一個檔案系統的暫存資料夾組好整組
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
stage=$(mktemp -d "./.$target.XXXXXX") || die 4 "無法在目前目錄建立暫存資料夾"
sh "$PROVISION_RUN_DIR/run.sh" --fetch "${paths[@]}" || die 4 "下載沒有完成，$target 維持原狀"
for path in "${paths[@]}"; do
  mode=0644
  [[ "$path" != *.sh ]] || mode=0755
  install_file "$PROVISION_RUN_DIR/$path" "$stage/new/$path" "$mode" || die 4 "無法寫入 $path"
done
install_file "$PROVISION_RUN_DIR/VERSION" "$stage/new/VERSION" 0644 || die 4 "無法寫入 VERSION"
# VERSION 也列入清單，修改或缺少時同樣會停止
version_sum=$(sha256sum <"$stage/new/VERSION") || die 4 "無法計算 VERSION 的校驗碼"
{
  for i in "${!paths[@]}"; do
    printf '%s  %s\n' "${sums[i]}" "${paths[i]}"
  done
  printf '%s  VERSION\n' "${version_sum%% *}"
} >"$stage/new/SHA256SUMS" || die 4 "無法寫入 SHA256SUMS"
chmod 0644 "$stage/new/SHA256SUMS" || die 4 "無法寫入 SHA256SUMS"

# 4. 下載期間舊複本可能被修改，替換前再檢查一次
[[ -n "$force" ]] || require_unmodified

# 5. 替換；從這裡到確認完成之前結束時，由 cleanup 還原
swapping=true
if exists "$target"; then
  mv "$target" "$stage/old" || die 4 "無法移開舊的 $target"
fi
mv "$stage/new" "$target" || die 4 "無法放入新的 $target"

# 6. 讀回確認後才回報成功
[[ -d "$target" ]] || die 4 "替換後找不到 $target"
check_target
if has_findings; then
  die 4 "替換後的 $target 與校驗碼清單不符"
fi
swapping=false
printf '成功：已下載 %s 個檔案到 %s\n' "${#paths[@]}" "$target"
