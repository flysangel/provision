#!/usr/bin/env bash
# provision:summary 只啟用穩定版的 main 與 community 套件來源
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

# 版本取自目前的系統；VERSION_ID 是 3.25.1 這種寫法，只留前兩段
version=$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")
[[ $version =~ ^[0-9]+\.[0-9]+ ]] || provision_die "無法從 /etc/os-release 取得 Alpine 版本"
mirror=https://dl-cdn.alpinelinux.org/alpine/v${BASH_REMATCH[0]}
content=$mirror/main$'\n'$mirror/community
repositories=/etc/apk/repositories

# 檔案內有不是註解也不是空白的行
active() {
  grep -Eqv '^[[:space:]]*(#|$)' "$1"
}

main_is_expected() {
  [[ -f $repositories && ! -L $repositories && $(stat -c %a "$repositories") == 644 ]] &&
    cmp -s - "$repositories" <<<"$content"
}

# apk 也讀取 repositories.d/*.list
extra=()
for file in /etc/apk/repositories.d/*.list; do
  if [[ -f $file ]] && active "$file"; then
    extra+=("$file")
  fi
done

if main_is_expected && ((${#extra[@]} == 0)); then
  provision_skip "套件來源已是穩定版的 main 與 community"
  exit 0
fi

# 先確認新的來源可用，失敗時不更動原本的設定
timeout=$(provision_value PROVISION_WAIT_TIMEOUT)
temporary=$(mktemp)
trap 'rm -f "$temporary"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
printf '%s\n' "$content" >"$temporary"
apk --wait "$timeout" update --repositories-file "$temporary" ||
  provision_die "無法使用 $mirror 的套件來源，沒有更動設定"

provision_write_file "$repositories" 644 <<<"$content"
for file in "${extra[@]}"; do
  provision_write_file "$file" "$(stat -c %a "$file")" < <(sed -E '/^[[:space:]]*(#|$)/!s/^/# /' "$file")
done

main_is_expected || provision_die "$repositories 的內容與預期不同"
for file in "${extra[@]}"; do
  ! active "$file" || provision_die "$file 仍有啟用的套件來源"
done
provision_ok "已設定套件來源：$mirror 的 main 與 community"
