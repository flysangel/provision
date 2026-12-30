#!/usr/bin/env bash
# provision:summary 安裝 Python 3、pip、虛擬環境與編譯 C 擴充所需的套件
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

home=
cleanup() {
  [[ -z $home ]] || rm -rf "$home"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# pip 會合併 PIP_* 環境變數與家目錄的設定，所以清空環境並使用暫時的家目錄，只留下全系統的值；
# 設定檔必須讓所有使用者都能讀取，所以固定 umask
clean() (
  cd "$home" || exit 1
  umask 022
  env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$home" LC_ALL=C.UTF-8 "$@"
)

# 印出全系統的設定值，沒有設定時不輸出
pip_get() {
  clean /usr/bin/pip config --global get "$1" 2>/dev/null || true
}

packages=(
  python3 python3-pip python3-venv python3-dev python-is-python3
  build-essential libssl-dev libffi-dev
)
installed=false
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || installed=true
done
provision_install "${packages[@]}"

home=$(mktemp -d)
python=$(clean sh -c 'python --version') || provision_die "無法執行 python"
[[ $python == "Python 3."* ]] || provision_die "python 不是 Python 3：$python"
pip=$(clean sh -c 'pip --version') || provision_die "無法執行 pip"
[[ $pip =~ ^pip\ ([^ ]+)\  ]] || provision_die "讀不出 pip 的版本：$pip"
pip=${BASH_REMATCH[1]}

settings=(
  global.timeout=60
  global.index-url=https://pypi.org/simple
)
# 沒有 EXTERNALLY-MANAGED 的系統（22.04）不會拒絕直接安裝到系統，改由 pip 設定要求虛擬環境
stdlib=$(clean /usr/bin/python3 -c 'import sysconfig; print(sysconfig.get_path("stdlib"))') ||
  provision_die "讀不出 Python 標準函式庫的位置"
[[ -d $stdlib ]] || provision_die "找不到 Python 標準函式庫：$stdlib"
[[ -e $stdlib/EXTERNALLY-MANAGED ]] || settings+=(global.require-virtualenv=true)

configured=false
for setting in "${settings[@]}"; do
  key=${setting%%=*}
  value=${setting#*=}
  [[ $(pip_get "$key") != "$value" ]] || continue
  output=$(clean /usr/bin/pip config --global set "$key" "$value" 2>&1) ||
    provision_die "寫入 pip 的 $key 失敗：$output"
  configured=true
done

# pip 也讀取 /etc/xdg 的全系統設定。一般使用者能改寫設定檔，就能更換 root 使用的套件來源
for file in /etc/pip.conf /etc/xdg/pip/pip.conf; do
  [[ -e $file ]] || continue
  mode=$(stat -L -c %a "$file")
  if (((8#$mode & 8#022) != 0 || (8#$mode & 8#444) != 8#444)); then
    chmod a+r,go-w "$file" || provision_die "無法修正 $file 的權限"
    configured=true
  fi
done

for setting in "${settings[@]}"; do
  key=${setting%%=*}
  value=${setting#*=}
  current=$(pip_get "$key")
  [[ $current == "$value" ]] || provision_die "pip 的 $key 不符：預期 $value，實際 ${current:-沒有設定}"
done

if $installed; then
  provision_ok "已安裝 $python 與 pip $pip"
else
  provision_skip "$python 與 pip $pip 已安裝"
fi
if $configured; then
  provision_ok "已寫入全系統 pip 設定"
else
  provision_skip "全系統 pip 設定已是預期內容"
fi
