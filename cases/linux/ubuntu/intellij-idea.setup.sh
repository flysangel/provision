#!/usr/bin/env bash
set -euo pipefail

tool=intellij-idea
directory=/opt/$tool
table=$PROVISION_TEST_SET/lib/desktop-apps.sh

# 首次開機時其他程序可能正在使用套件清單
install_packages() {
  local count=0
  until apt-get update; do
    count=$((count + 1))
    ((count < 60)) || return 1
    sleep 5
  done
  # 有 TERM 但沒有終端機時，26.04 的套件設定會失敗
  env -u TERM DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 \
    apt-get -o DPkg::Lock::Timeout=300 install -y --no-install-recommends "$@"
}

# 假的舊版本，附一個標記檔
old_version() {
  mkdir -p "$directory/bin"
  printf '{\n  "name": "IntelliJ IDEA",\n  "version": "0.0.1",\n  "productCode": "IC"\n}\n' \
    >"$directory/product-info.json"
  echo old >"$directory/provision-case-marker"
}

case $PROVISION_TEST_CASE in
replace) old_version ;;
bad-checksum)
  old_version
  # 另留一份供驗證腳本確認原有的內容不變
  cp -a "$directory" /var/tmp/provision-case-idea
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^($tool\|[^|]*\|)[0-9a-f]{64}\|/\1$wrong|/" "$table"
  grep -q "^$tool|[^|]*|$wrong|" "$table"
  ;;
desktop)
  # 先有桌面與遠端桌面使用者 bigred
  sh "$PROVISION_TEST_SET/run.sh" ubuntu/xfce.sh
  # 操作與辨認視窗的工具
  install_packages xdotool libgtk-3-bin x11-utils
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
