#!/usr/bin/env bash
# provision:summary 安裝 Postman
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/desktop-apps.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/desktop-apps.sh"

provision_require_root
provision_no_args "$@"

api=https://dl.pstmn.io/api/version/latest
url=https://dl.pstmn.io/download/latest/linux64
target=/opt/postman
icon=app/resources/app/assets/icon.png

# 下載、確認、解壓並取代。暫存目錄與目的地在同一個目錄；不論成敗或中斷都清除
fetch() (
  version=$1 work=''

  # shellcheck disable=SC2329 # 由 trap 呼叫
  cleanup() {
    trap '' HUP INT TERM
    rm -rf ${work:+"$work"}
  }

  umask 022
  mkdir -p "${target%/*}" || provision_die "無法建立安裝 Postman 的目錄"
  trap cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  work=$(mktemp -d "${target%/*}/.provision.XXXXXX") || provision_die "無法建立暫存目錄"

  provision_desktop_app_download "$url" "$work/download"
  provision_install tar gzip
  # 擁有者是執行者（root）；壓縮檔內的權限不一定讓其他使用者可用
  if ! mkdir "$work/new" ||
    ! tar -xzf "$work/download" -C "$work/new" --strip-components=1 --no-same-owner </dev/null ||
    ! chmod -R u+rwX,go+rX,go-w,ug-s "$work/new"; then
    provision_die "無法解開 Postman"
  fi
  # 壓縮檔很大，先刪除以節省空間
  rm -f "$work/download"

  # 沒有固定的校驗碼，所以確認套件名稱與版本
  # shellcheck disable=SC2154 # 由 lib/desktop-apps.sh 定義；只取最外層的字串
  name=$(awk "${_provision_desktop_app_json//version/name}" "$work/new/app/resources/app/package.json" 2>/dev/null) ||
    name=
  [[ ${name,,} == postman ]] || provision_die "下載的檔案不是 Postman"
  actual=$(_provision_desktop_app_probe postman "$work/new")
  [[ $actual == "$version" ]] ||
    provision_die "下載的 Postman 版本是 $actual，版本 API 是 $version；上游可能正在發佈新版，請稍後再試"
  [[ -x $work/new/Postman ]] || provision_die "下載的 Postman 沒有可執行的 Postman"
  [[ -f $work/new/$icon ]] || provision_die "下載的 Postman 沒有圖示 $icon"

  # Ubuntu 24.04 起限制非特權的 user namespace，沙箱需要 setuid 的輔助程式。chown 會清除 setuid，所以先做
  find "$work/new" -type f -name chrome-sandbox -exec chown root:root {} +
  find "$work/new" -type f -name chrome-sandbox -exec chmod 4755 {} +

  provision_desktop_app_replace "$work/new" "$target"
)

# 執行所需的套件；24.04 起部分套件改名
# shellcheck disable=SC1091 # 目標機器的檔案
release=$(. /etc/os-release && printf '%s' "$VERSION_ID")
suffix=
if dpkg --compare-versions "$release" ge 24.04; then
  suffix=t64
fi
provision_install libnss3 libgbm1 libxkbfile1 libsecret-1-0 libnotify4 libxss1 xdg-utils \
  "libgtk-3-0$suffix" "libasound2$suffix"

provision_install curl ca-certificates
response=$(curl -fsSL --retry 3 --connect-timeout 30 "$api") || provision_die "下載失敗：$api"
# shellcheck disable=SC2154 # 由 lib/desktop-apps.sh 定義
latest=$(awk "$_provision_desktop_app_json" <<<"$response")
[[ $latest =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || provision_die "無法確認 Postman 的最新版本：$api 的回應沒有版本"

current=$(provision_desktop_app_version postman)
[[ $current == "$latest" ]] || fetch "$latest"
installed=$(provision_desktop_app_version postman)
[[ $installed == "$latest" ]] ||
  provision_die "安裝後的 Postman 版本是 ${installed:-沒有安裝}，不是 $latest"
[[ -f $target/$icon ]] || provision_die "找不到圖示 $target/$icon"

provision_desktop_app_menu postman.desktop <<EOF
[Desktop Entry]
Type=Application
Name=Postman
Exec=$target/Postman %U
Icon=$target/$icon
Terminal=false
Categories=Development;
EOF

if [[ $current == "$latest" ]]; then
  ((PROVISION_CHANGED == 0)) || provision_ok "已寫入 Postman 的選單項目"
  provision_skip "Postman 已是 $latest"
elif [[ -n $current ]]; then
  provision_ok "Postman 已由 $current 換成 $latest"
else
  provision_ok "已安裝 Postman $latest"
fi
