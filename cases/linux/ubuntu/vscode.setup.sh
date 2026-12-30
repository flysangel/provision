#!/usr/bin/env bash
set -euo pipefail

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

# write_as <使用者> <路徑>：內容取自標準輸入
write_as() {
  # shellcheck disable=SC2016 # 由使用者身分的 shell 展開
  runuser -u "$1" -- sh -c 'mkdir -p "$(dirname "$1")" && cat >"$1"' sh "$2"
}

# 已有 VS Code 設定與擴充功能的使用者；另留一份校驗碼供驗證腳本比對
create_dave() {
  local home=/home/dave
  useradd -m -s /bin/bash -u 1002 dave
  write_as dave "$home/.config/Code/User/settings.json" <<<'{"editor.fontSize": 42}'
  write_as dave "$home/.config/Code/User/snippets/custom.json" <<<'{}'
  write_as dave "$home/.vscode/extensions/custom.old-1.0.0/package.json" <<<'{"name": "old", "publisher": "custom"}'
  write_as dave "$home/.config/crossnote/style.less" <<<'.custom { color: red; }'
  find "$home/.config" "$home/.vscode" -type f -exec sha256sum {} + | sort >/var/lib/provision-case/dave
}

# 假的舊版字型；另留一份供驗證腳本確認原有的目錄不變
create_old_font() {
  local target=/usr/local/share/fonts/lxgw-wenkai-tc
  mkdir -p "$target"
  echo 0.0.1 >"$target/VERSION"
  echo old >"$target/old.ttf"
  cp -r "$target" /var/lib/provision-case/font
}

mkdir -p /var/lib/provision-case
chmod 0700 /var/lib/provision-case

case $PROVISION_TEST_CASE in
fresh) useradd -m -s /bin/bash -u 1001 alice ;;
settings)
  useradd -m -s /bin/bash -u 1001 alice
  create_dave
  # 沒有 VS Code 的設定，但已有 Markdown 預覽的樣式
  useradd -m -s /bin/bash -u 1003 erin
  write_as erin /home/erin/.config/crossnote/style.less <<<'.custom { color: red; }'
  ;;
resume)
  # 上次安裝擴充功能時中斷：目錄已建立，標記還在
  useradd -m -s /bin/bash -u 1001 alice
  write_as alice /home/alice/.config/provision/vscode-incomplete <<<'incomplete'
  write_as alice /home/alice/.config/Code/User/settings.json <<<'{}'
  runuser -u alice -- mkdir -p /home/alice/.vscode/extensions
  ;;
reset) create_dave ;;
replace-font) create_old_font ;;
bad-checksum)
  create_old_font
  table=$PROVISION_TEST_SET/lib/desktop-apps.sh
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^(lxgw-wenkai-tc\|[^|]*\|)[0-9a-f]{64}\|/\1$wrong|/" "$table"
  grep -q "^lxgw-wenkai-tc|[^|]*|$wrong|" "$table"
  ;;
bad-fingerprint)
  table=$PROVISION_TEST_SET/lib/apt-source.sh
  wrong=$(printf '%040d' 0)
  sed -i -E "s/^( *'vscode\|.*\|)[0-9A-F]{40}'/\1$wrong'/" "$table"
  grep -q "^ *'vscode|.*|$wrong'" "$table"
  ;;
desktop)
  install_packages xdotool libgtk-3-bin
  # 建立可遠端登入的 bigred
  sh "$PROVISION_TEST_SET/run.sh" ubuntu/xfce.sh
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
