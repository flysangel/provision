#!/usr/bin/env bash
# provision:summary 安裝 Node.js 與 npm，並關閉 npm 的 fund 與 audit 訊息
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/nodejs.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/nodejs.sh"

provision_require_root
provision_no_args "$@"
timeout=$(provision_value PROVISION_WAIT_TIMEOUT)
action=$(provision_nodejs_action)

url=https://deb.nodesource.com/node_$PROVISION_NODEJS_MAJOR.x
key_url=https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key
key=/etc/apt/keyrings/provision-nodesource.asc
list=/etc/apt/sources.list.d/provision-nodesource.list
source_files=("$key" "$list")

work=
sources_pending=0

# 選定要安裝的版本前停止時，還原原本的套件來源與金鑰
cleanup() {
  local file
  [[ -n $work ]] || return 0
  if [[ $sources_pending == 1 ]]; then
    for file in "${source_files[@]}"; do
      if [[ -e $work/backup/${file##*/} ]]; then
        cp -p "$work/backup/${file##*/}" "$file"
      else
        rm -f "$file"
      fi
    done
  fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 同一個網址的 signed-by 不同時，apt 完全不能讀取來源；不自行刪除別人的來源
require_no_other_source() {
  local file
  for file in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
    [[ -f $file && $file != "$list" ]] || continue
    ! awk -v url="$url" '
      {
        sub(/#.*/, "")
        for (i = 1; i <= NF; i++) {
          word = $i
          sub(/^[Uu][Rr][Ii][Ss]:/, "", word)
          sub(/\/+$/, "", word)
          if (word == url) found = 1
        }
      }
      END { exit !found }
    ' "$file" || provision_die "$file 已有同一個 NodeSource 套件來源（$url）；請先移除它再執行"
  done
}

write_sources() {
  local file deadline=$((SECONDS + timeout))
  mkdir "$work/backup"
  for file in "${source_files[@]}"; do
    [[ ! -e $file ]] || cp -p "$file" "$work/backup/"
  done
  sources_pending=1
  provision_write_file "$key" 644 <"$work/nodesource.asc"
  provision_write_file "$list" 644 <<<"deb [signed-by=$key] $url nodistro main"
  # 清單的鎖不適用 DPkg::Lock::Timeout，所以在時限內重試
  until provision_apt_get "$timeout" -o APT::Update::Error-Mode=any update; do
    ((SECONDS + 5 < deadline)) || provision_die "更新套件清單失敗，還原原本的套件來源"
    sleep 5
  done
}

# 印出 NodeSource 中可安裝的最新版本，沒有時不輸出；apt-cache 由新到舊列出
latest_version() {
  local listed
  listed=$(apt-cache madison nodejs)
  awk -F ' *[|] *' -v url="$url" -v prefix="$PROVISION_NODEJS_MAJOR." '
    !found && substr($2, 1, length(prefix)) == prefix &&
      substr($3, 1, length(url)) == url && substr($3, length(url) + 1, 1) ~ /[ \/]/ { print $2; found = 1 }
  ' <<<"$listed"
}

install_nodejs() {
  local version package
  local -a options=(--no-install-recommends --allow-downgrades) packages=()
  provision_install gpg ca-certificates curl
  work=$(mktemp -d)
  curl -fsSL --retry 5 --connect-timeout 30 -o "$work/nodesource.asc" "$key_url" ||
    provision_die "無法下載 NodeSource 套件來源的簽章金鑰"
  provision_nodejs_check_key "$work/nodesource.asc"
  write_sources
  version=$(latest_version)
  [[ -n $version ]] || provision_die "NodeSource 沒有可安裝的 Node.js $PROVISION_NODEJS_MAJOR，還原原本的套件來源"
  sources_pending=0

  packages=("nodejs=$version")
  # 上游的套件已含 npm 與標頭檔，與 Ubuntu 的這兩個套件檔案重複，必須在同一個指令移除
  for package in npm libnode-dev; do
    ! _provision_is_installed "$package" || packages+=("$package-")
  done
  # 已安裝同一個版本但缺少 npm 或不能執行時，重新安裝才會補回檔案
  [[ $action != npm && $action != "replace 無法判斷" ]] || options+=(--reinstall)
  provision_apt_get "$timeout" install "${options[@]}" "${packages[@]}" ||
    provision_die "安裝 Node.js 失敗：${packages[*]}"
  _provision_is_installed nodejs || provision_die "套件沒有安裝成功：nodejs"
}

# 使用暫時的家目錄，不在 root 的家目錄留下檔案
npm_version() {
  local home version
  home=$(mktemp -d)
  version=$(_provision_nodejs_npm "$home" --version) || version=
  rm -rf "$home"
  [[ -n $version ]] || return 1
  printf '%s\n' "$version"
}

if [[ $action != skip ]]; then
  require_no_other_source
  install_nodejs
  hash -r
  current=$(provision_nodejs_action)
  [[ $current == skip ]] || provision_die "安裝後的 Node.js 或 npm 不是預期的狀態（$current）"
fi

node=$(env -u NODE_OPTIONS node --version) || provision_die "無法執行 node"
node=${node#v}
npm=$(npm_version) || provision_die "無法執行 npm"
provision_nodejs_npm_config

case $action in
skip) provision_skip "Node.js 已是 $node（npm $npm）" ;;
install) provision_ok "已安裝 Node.js $node 與 npm $npm" ;;
npm) provision_ok "已補上 npm $npm（Node.js $node）" ;;
replace*) provision_ok "Node.js 已由 ${action#replace } 換成 $node（npm $npm）" ;;
esac
if [[ $PROVISION_CHANGED == 1 ]]; then
  provision_ok "已關閉 npm 的 fund 與 audit 訊息"
else
  provision_skip "npm 的 fund 與 audit 訊息已關閉"
fi
