# shellcheck shell=bash
# 勾選安裝器：程式、版本檔、選單項目與隱藏的捷徑。在 lib/common.sh 與 lib/system.sh 之後載入，不單獨執行。

# 從選單隱藏的捷徑；與 005 的 spec.md「確定的清單」相同
_provision_desktop_installer_hidden=(
  qterminal-drop
  vim
  debian-uxterm
  debian-xterm
)

_provision_desktop_installer_changed=0

# 寫入檔案並累計是否有改動；參數同 provision_write_file
_provision_desktop_installer_write() {
  provision_write_file "$@"
  ((PROVISION_CHANGED == 0)) || _provision_desktop_installer_changed=1
}

_provision_desktop_installer_program() {
  cat <<'EOF'
#!/usr/bin/env bash
# 由 provision 的 ubuntu/lxqt.sh 產生：從桌面勾選並執行 provision 的 Ubuntu 腳本。
# 以一般使用者執行，沒有參數；每一項以 sudo 執行。
# 結束碼：0 為全部成功或略過，或使用者取消；1 為有任何失敗、沒有 sudo 權限或無法取得清單。
# PROVISION_RELEASE_URL 與 PROVISION_RAW_URL 只供測試，後者由 run.sh 讀取。
set -euo pipefail
# sudo 會合併呼叫端的 umask；太嚴格時，腳本以 root 建立的檔案其他人會讀不到
umask 022
# 版本只由版本檔決定
unset PROVISION_VERSION PROVISION_RUN_DIR

version_file=/etc/provision/installer-version
release_url=${PROVISION_RELEASE_URL:-https://github.com/flysangel/provision/releases}
log=$HOME/.cache/provision-installer/last.log
title='Provision 安裝器'
work=

# zenity 有些文字會當作標記語言與跳脫字元解讀，各版本又不相同，所以一律換成全形
plain() {
  local text=${1//[[:cntrl:]]/ }
  text=${text//&/＆}
  text=${text//</＜}
  text=${text//>/＞}
  text=${text//\\/＼}
  # 開頭的 - 會被當成選項
  [[ $text != -* ]] || text=" $text"
  printf '%s' "$text"
}

# 說明原因並以 1 結束；從選單開啟時看不到 stderr，所以同時顯示視窗
fail() {
  progress_close
  printf '錯誤：%s\n' "$1" >&2
  zenity --error --width=480 --title="$title" --text="$(plain "$1")" </dev/null >/dev/null || true
  exit 1
}

# 進度視窗由描述符 3 控制，關閉描述符時視窗也會關閉
progress_open() {
  exec 3> >(exec zenity --progress --pulsate --auto-close --no-cancel --width=480 \
    --title="$title" --text="$1" >/dev/null 4>&-)
}

# 使用者可能已關閉視窗；在子 shell 寫入，SIGPIPE 才不會結束安裝器
progress_text() {
  (printf '# %s\n' "$1" >&3) 2>/dev/null || true
}

progress_close() {
  exec 3>&-
}

# 描述符 4 是紀錄檔。經由它讀取，同時開啟另一個安裝器而換掉檔案時，仍讀到自己的內容
log_size() {
  stat -L -c %s /dev/fd/4
}

# last_line <開頭> <起點>：印出紀錄中從起點之後，最後一個以它開頭的行（不含開頭）
last_line() {
  tail -c "+$(($2 + 1))" /dev/fd/4 | LC_ALL=C sed -n "s/^$1//p" | tail -n 1
}

# 把整組下載到 $work/provision-ubuntu；原因寫入紀錄。
# 主機上沒有 run.sh，所以先取得該版的 run.sh，由它決定版本、下載並比對校驗碼
download_set() {
  local tag=v$version url
  local -a options=(-v "$version")
  if [[ -z $version ]]; then
    options=()
    url=$(curl -fsSL --retry 3 --connect-timeout 30 -o /dev/null -w '%{url_effective}' "$release_url/latest" 2>&4) || {
      echo "錯誤：無法得知最新的已發佈版本，請確認網路連線" >&4
      return 1
    }
    tag=${url##*/}
    [[ $url == */releases/tag/v* && $tag =~ ^v[0-9]+(\.[0-9]+){2}$ ]] || {
      echo "錯誤：無法得知最新的已發佈版本" >&4
      return 1
    }
  fi
  curl -fsSL --retry 3 --connect-timeout 30 -o "$work/run.sh" "$release_url/download/$tag/run.sh" 2>&4 || {
    echo "錯誤：無法下載 $tag 的 run.sh，請確認網路連線" >&4
    return 1
  }
  # 不以 -v 傳入查到的版本，否則來源會變成「指定」
  (cd "$work" && exec sh ./run.sh "${options[@]}" download ubuntu) </dev/null >&4 2>&1 3>&- 4>&-
}

cleanup() {
  [[ -z $work ]] || rm -rf "$work"
}

if [[ $# != 0 ]]; then
  echo "錯誤：不接受參數" >&2
  exit 1
fi
if ! command -v zenity >/dev/null; then
  echo "錯誤：找不到 zenity" >&2
  exit 1
fi

# 1. 確認 sudo
sudo -n true </dev/null >/dev/null 2>&1 ||
  fail "目前的使用者不能免密碼使用 sudo，無法安裝。請改用屬於 sudo 群組的使用者登入，或請管理者處理。"

# 2. 下載整組；清單與執行都用這一組
version=$(cat "$version_file" 2>/dev/null) || fail "無法讀取 $version_file，請重新執行 ubuntu/lxqt.sh"
[[ -z $version || $version =~ ^[0-9]+(\.[0-9]+){2}$ ]] || fail "$version_file 的內容不是版本"

# 先刪除再建立，權限才一定是只有本人可讀
(umask 077 && mkdir -p "${log%/*}" && rm -f "$log" && : >"$log") || fail "無法建立紀錄檔 $log"
exec 4>>"$log" || fail "無法寫入紀錄檔 $log"

# 執行中的腳本結束後才會處理這些訊號，所以不會刪掉它正在使用的檔案
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
work=$(mktemp -d) || fail "無法建立暫存目錄"
progress_open "正在取得腳本清單"
if ! download_set; then
  reason=$(last_line 錯誤： 0)
  fail "無法取得腳本清單：${reason:-下載失敗}。紀錄在 $log"
fi
progress_close

scripts=$work/provision-ubuntu
{ IFS= read -r version && IFS= read -r source; } <"$scripts/VERSION" || fail "下載的 VERSION 內容不完整"
title="Provision 安裝器 - provision $version（$source）"

# 3. 列出並勾選
[[ -r $scripts/ubuntu/index.tsv ]] || fail "版本 $version 沒有 ubuntu/index.tsv"
names=()
rows=()
while IFS=$'\t' read -r path summary _; do
  name=${path#ubuntu/}
  name=${name%.sh}
  # 略過標題列與示範腳本
  [[ $path == "ubuntu/$name.sh" && $name =~ ^[a-z0-9][a-z0-9-]*$ && $name != demo-* ]] || continue
  names+=("$name")
  rows+=(FALSE "$name" "$(plain "$summary")")
done <"$scripts/ubuntu/index.tsv"
((${#names[@]} > 0)) || fail "版本 $version 的清單沒有可用的腳本"

status=0
selected=$(zenity --list --checklist --width=900 --height=640 --title="$title" \
  --text="勾選要安裝或設定的項目，按下確定後依序執行。" \
  --column=選取 --column=項目 --column=說明 --print-column=2 --separator='|' \
  "${rows[@]}" </dev/null 4>&-) || status=$?
# 1 是取消或關閉視窗
((status <= 1)) || fail "無法顯示清單（zenity 的結束碼 $status）"
((status == 0)) || exit 0
queue=()
for name in "${names[@]}"; do
  [[ "|$selected|" != *"|$name|"* ]] || queue+=("$name")
done
# 沒有勾選任何項目，視同取消
((${#queue[@]} > 0)) || exit 0

# 4. 逐項執行；一項失敗不影響後面的項目
progress_open "正在執行；關閉這個視窗不會中斷。"
results=()
failed=0
number=0
for name in "${queue[@]}"; do
  number=$((number + 1))
  progress_text "正在執行 $name（$number/${#queue[@]}）；關閉這個視窗不會中斷。"
  printf '\n== ubuntu/%s.sh ==\n' "$name" >&4
  start=$(log_size)
  status=0
  sudo -n sh "$scripts/run.sh" "ubuntu/$name.sh" </dev/null >&4 2>&1 3>&- 4>&- || status=$?
  reason=
  if ((status != 0)); then
    result=失敗
    failed=$((failed + 1))
    reason=$(last_line 錯誤： "$start")
    reason=${reason:-結束碼 $status}
  elif [[ -n $(last_line 成功： "$start") ]]; then
    result=成功
  else
    result=略過
    reason=$(last_line 略過： "$start")
  fi
  results+=("$name" "$result" "$(plain "$reason")")
  printf '%s：%s%s\n' "$name" "$result" "${reason:+（$reason）}"
done
progress_close

# 5. 結果清單
text="全部完成，沒有失敗的項目。"
((failed == 0)) || text="有 $failed 項失敗，其他項目已執行完成。"
zenity --list --width=900 --height=480 --title="$title" \
  --text="$text 紀錄在 $(plain "$log")" \
  --column=項目 --column=結果 --column=原因 \
  "${results[@]}" </dev/null >/dev/null 4>&- || true
((failed == 0)) || exit 1
EOF
}

# 安裝程式、版本檔、選單項目與隱藏的捷徑；有改動時 PROVISION_CHANGED 為 1，否則為 0
provision_desktop_installer_install() {
  local version source name applications=/usr/local/share/applications
  _provision_desktop_installer_changed=0

  { IFS= read -r version && IFS= read -r source; } <"$PROVISION_RUN_DIR/VERSION" ||
    provision_die "無法讀取這一趟的版本"
  case $source in
  指定) version+=$'\n' ;;
  自動選) version= ;; # 空檔表示每次開啟時使用最新的已發佈版本
  *) provision_die "不認得的版本來源：$source" ;;
  esac

  _provision_desktop_installer_write /usr/local/bin/provision-installer 0755 < <(_provision_desktop_installer_program)
  _provision_desktop_installer_write /etc/provision/installer-version 0644 < <(printf '%s' "$version")
  _provision_desktop_installer_write "$applications/provision-installer.desktop" 0644 <<'EOF'
[Desktop Entry]
Type=Application
Name=Provision 安裝器
Comment=勾選並安裝 provision 的項目
Exec=provision-installer
Icon=system-software-install
Terminal=false
Categories=System;
EOF
  # 這個目錄優先於 /usr/share，同名的檔案會蓋過套件的捷徑；還沒安裝的也先放入。
  # Exec 與 NoDisplay 讓不處理 Hidden 或要求完整內容的選單程式也不顯示它
  for name in "${_provision_desktop_installer_hidden[@]}"; do
    _provision_desktop_installer_write "$applications/$name.desktop" 0644 <<EOF
[Desktop Entry]
Type=Application
Name=$name
Exec=true
NoDisplay=true
Hidden=true
EOF
  done
  # shellcheck disable=SC2034 # 由載入的腳本使用
  PROVISION_CHANGED=$_provision_desktop_installer_changed
}
