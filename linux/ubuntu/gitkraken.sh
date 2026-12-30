#!/usr/bin/env bash
# provision:summary 安裝 GitKraken
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/desktop-apps.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/desktop-apps.sh"

provision_require_root
provision_no_args "$@"

# 上游只公布最新版的固定網址，沒有校驗碼；版本由轉址網址取得
latest=https://release.gitkraken.com/linux/gitkraken-amd64.deb

# 印出已安裝的版本；沒有安裝時沒有輸出
installed_version() {
  ! _provision_is_installed gitkraken || dpkg-query -W -f '${Version}' gitkraken
}

provision_install curl ca-certificates
# 這個網址不接受 HEAD，所以用不跟隨轉址的 GET
target=$(curl -fsS --retry 3 --connect-timeout 30 -o /dev/null -w '%{redirect_url}' "$latest") ||
  provision_die "無法取得 GitKraken 的下載網址：$latest"
pattern='^https://release\.gitkraken\.(dev|com)/([^?#[:space:]]*/)?([0-9]+\.[0-9]+\.[0-9]+)/[^[:space:]]*$'
[[ $target =~ $pattern ]] ||
  provision_die "無法確認 GitKraken 的版本：$latest 轉到 ${target:-（沒有轉址）}"
version=${BASH_REMATCH[3]}

current=$(installed_version)
# 套件版本可能帶 Debian 修訂號
if [[ $current == "$version" || $current == "$version"-* ]]; then
  provision_skip "GitKraken 已是 $current"
  exit 0
fi

work=''
trap 'rm -rf ${work:+"$work"}' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
work=$(mktemp -d /tmp/provision-gitkraken.XXXXXX)
# apt 以 _apt 身分讀取本機的 .deb
chmod 755 "$work"
package=$work/gitkraken-amd64.deb
provision_desktop_app_download "$target" "$package"
chmod 644 "$package"

name=$(dpkg-deb -f "$package" Package) || provision_die "下載的檔案不是 Debian 套件：$target"
actual=$(dpkg-deb -f "$package" Version)
architecture=$(dpkg-deb -f "$package" Architecture)
[[ $name == gitkraken && ($actual == "$version" || $actual == "$version"-*) && $architecture == amd64 ]] ||
  provision_die "下載的套件不符：預期 gitkraken $version amd64，實際 $name $actual $architecture"

timeout=$(provision_value PROVISION_WAIT_TIMEOUT) || exit 1
# 相依套件要由套件清單取得；首次開機時也可能還沒有網路，所以在時限內重試
deadline=$((SECONDS + timeout))
until provision_apt_get "$timeout" -o APT::Update::Error-Mode=any update; do
  ((SECONDS + 5 < deadline)) || provision_die "更新套件清單失敗"
  sleep 5
done
# GitKraken 以 libsecret 保存登入資訊
provision_apt_get "$timeout" install --no-install-recommends --allow-downgrades "$package" libsecret-1-0 ||
  provision_die "安裝 GitKraken 失敗"

installed=$(installed_version)
[[ $installed == "$version" || $installed == "$version"-* ]] ||
  provision_die "安裝後的 GitKraken 版本是 ${installed:-沒有安裝}，不是 $version"
if [[ -n $current ]]; then
  provision_ok "GitKraken 已由 $current 換成 $installed"
else
  provision_ok "已安裝 GitKraken $installed"
fi
