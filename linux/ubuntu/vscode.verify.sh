#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

# as_user <使用者> <命令>...：在該使用者的家目錄執行
as_user() {
  local user=$1
  shift
  runuser -u "$user" -- env -u DISPLAY HOME="/home/$user" USER="$user" LOGNAME="$user" \
    sh -c 'cd && exec "$@"' sh "$@" </dev/null
}

case=$PROVISION_TEST_CASE
stage=$PROVISION_TEST_STAGE
out=$PROVISION_TEST_OUTPUT
first=$out/run-1.txt
second=$out/run-2.txt
runs=("$out"/run-*.txt)
list=/etc/apt/sources.list.d/provision-vscode.list
key=/etc/apt/keyrings/provision-vscode.asc
fonts=/usr/local/share/fonts
font_directory=$fonts/lxgw-wenkai-tc
family='LXGW WenKai Mono TC'

# 1. 預期失敗的案例
if [[ $case == bad-fingerprint ]]; then
  for file in "${runs[@]}"; do
    grep -Eq '^錯誤：vscode 套件來源的簽章金鑰不符：預期 0{40}，' "$file" || fail "$file 沒有說明指紋不符"
  done
  [[ ! -e $list && ! -e $key ]] || fail "留下了套件來源或金鑰"
  ! installed code || fail "已安裝 code"
  echo "state: source=none"
  exit
fi

left=$(find "$fonts" -mindepth 1 -maxdepth 1 \( -name '.provision*' -o -name 'lxgw-wenkai-tc?*' \))
[[ -z $left ]] || fail "留下了檔案：$left"

if [[ $case == bad-checksum ]]; then
  for file in "${runs[@]}"; do
    grep -q '^錯誤：.*lxgw-wenkai-tc.*校驗碼不符' "$file" || fail "$file 沒有說明校驗碼不符"
  done
  # 22.04 的 fontconfig 會在字型目錄寫入 .uuid
  diff -r -x .uuid /var/lib/provision-case/font "$font_directory" >&2 || fail "原有的字型被更動"
  echo "state: font=unchanged"
  exit
fi

# 2. 套件與來源
installed code || fail "沒有安裝 code"
version=$(dpkg-query -W -f '${Version}' code)
files=$(grep -rlF packages.microsoft.com /etc/apt --include='*.list' --include='*.sources') || files=
[[ $files == "$list" ]] || fail "Microsoft 的來源檔不符：$files"
[[ $(<"$list") == "deb [arch=amd64 signed-by=$key] https://packages.microsoft.com/repos/code stable main" ]] ||
  fail "$list 的內容不符：$(<"$list")"
[[ -s $key ]] || fail "沒有 $key"
answer=$(LC_ALL=C debconf-show code)
grep -Eq 'code/add-microsoft-repo: *false$' <<<"$answer" || fail "沒有設定 code 套件不要自行加入來源"
[[ -s /usr/share/applications/com.microsoft.VSCode.desktop ]] || fail "沒有選單項目 com.microsoft.VSCode.desktop"
echo "state: code=$version"

# 3. 字型
font_version=$(sed -n 's/^lxgw-wenkai-tc|\([^|]*\)|.*/\1/p' "$PROVISION_TEST_SET/lib/desktop-apps.sh")
[[ -n $font_version ]] || fail "讀不到期望的字型版本"
[[ $(<"$font_directory/VERSION") == "$font_version" ]] || fail "字型的版本不是 $font_version"
# 以一般使用者的身分執行，確認檔案的權限
[[ $(runuser -u nobody -- fc-list ":family=$family" file) == *"$font_directory/"* ]] || fail "找不到字型 $family"
[[ $(runuser -u nobody -- fc-match "$family" family) == *"$family"* ]] || fail "fc-match 選到的字型不是 $family"
echo "state: font=$(find "$font_directory" -type f -exec sha256sum {} + | sort | sha256sum)"

# 4. 輸出
grep -qxF "成功：已設定 VS Code $version" "$first" || fail "第一次執行沒有回報成功"
message="已安裝 lxgw-wenkai-tc $font_version"
[[ $case != replace-font ]] || message="lxgw-wenkai-tc 已由 0.0.1 換成 $font_version"
grep -qxF "成功：$message" "$first" || fail "第一次執行沒有回報：$message"
if [[ -e $second ]]; then
  grep -qxF "略過：lxgw-wenkai-tc 已是 $font_version" "$second" || fail "第二次執行沒有標明略過字型"
  if [[ $case == reset ]]; then
    grep -qxF "成功：已設定 VS Code $version" "$second" || fail "重設的第二次執行沒有回報成功"
  else
    ! grep '^成功：' "$second" >&2 || fail "第二次執行沒有改動，卻回報成功"
    grep -qxF "略過：VS Code 已是預期的狀態，版本 $version" "$second" || fail "第二次執行沒有標明略過"
  fi
fi

# 5. 使用者的預設設定與擴充功能
extensions=(
  MS-CEINTL.vscode-language-pack-zh-hant
  foxundermoon.shell-format
  DavidAnson.vscode-markdownlint
  shd101wyy.markdown-preview-enhanced
  redhat.vscode-yaml
  exiasr.hadolint
)
custom_style='.custom { color: red; }'

# check_user <使用者>
check_user() {
  local user=$1 home=/home/$1 settings=/home/$1/.config/Code/User/settings.json
  local style=/home/$1/.config/crossnote/style.less listed id line reported
  listed=$(as_user "$user" code --list-extensions --show-versions) || fail "無法列出 $user 的擴充功能"
  reported=$(grep "^成功：已為 $user 安裝擴充功能：" "$first") || fail "沒有寫明 $user 的擴充功能"
  for id in "${extensions[@]}"; do
    line=$(grep -iE "^${id//./\\.}@[0-9]" <<<"$listed") || fail "$user 沒有擴充功能 $id"
    # 重設時會重新安裝，商店可能剛好有新版
    [[ $case == reset || $reported == *"$id ${line#*@}"* ]] || fail "輸出沒有寫明 $user 的 $id ${line#*@}"
  done

  for line in "\"editor.fontFamily\": \"'$family', monospace\"" "\"markdown.preview.fontFamily\": \"'$family', monospace\"" \
    '"redhat.telemetry.enabled": false'; do
    grep -qF -- "$line" "$settings" || fail "$user 的 settings.json 沒有 $line"
  done
  ! grep -qF '*.txt' "$settings" || fail "$user 的 settings.json 含有 *.txt"
  grep -qF '"locale": "zh-tw"' "$home/.vscode/argv.json" || fail "$user 的介面語系不是 zh-tw"
  if [[ $user == erin ]]; then
    [[ $(<"$style") == "$custom_style" ]] || fail "$user 原有的預覽樣式改變了"
    grep -qF "略過：$user 已有 Markdown 預覽的樣式" "$first" || fail "沒有標明略過 $user 的預覽樣式"
  else
    grep -qF "font-family: \"$family\";" "$style" || fail "$user 的預覽字型不符"
    ! grep -qF custom "$style" || fail "$user 原本的預覽樣式仍在"
  fi

  [[ ! -e $home/.config/provision/vscode-incomplete ]] || fail "$user 留下了未完成的標記"
  [[ -z $(find "$home/.config" "$home/.vscode" ! -user "$user") ]] || fail "$user 的設定有不屬於本人的檔案"
  if [[ -e $second && $case != reset ]]; then
    grep -qxF "略過：$user 已有 VS Code 的設定，不更動" "$second" || fail "第二次執行沒有標明略過 $user"
  fi
  # VS Code 開啟後會改寫設定，所以有登入的案例不列入
  if [[ $case != desktop ]]; then
    echo "state: $user=$(sha256sum "$settings" "$home/.vscode/argv.json" "$style" | sha256sum)"
    [[ $case == reset ]] || echo "state: $user-extensions=$(sort <<<"$listed" | tr '\n' ' ')"
  fi
}

users=()
case $case in
fresh | resume) users=(alice) ;;
settings) users=(alice erin) ;;
reset) users=(dave) ;;
desktop) [[ $stage == login ]] || users=(bigred) ;;
replace-font) ;;
*) fail "不認得的案例：$case" ;;
esac
for user in "${users[@]}"; do
  check_user "$user"
done

case $case in
settings)
  actual=$(find /home/dave/.config /home/dave/.vscode -type f -exec sha256sum {} + | sort)
  [[ $actual == "$(</var/lib/provision-case/dave)" ]] || fail "dave 的設定改變了"
  for file in "${runs[@]}"; do
    grep -qxF '略過：dave 已有 VS Code 的設定，不更動' "$file" || fail "$file 沒有標明略過 dave"
    ! grep -q '^警告：' "$file" || fail "$file 不應警告"
  done
  ;;
reset)
  for file in /home/dave/.config/Code/User/snippets/custom.json /home/dave/.vscode/extensions/custom.old-1.0.0; do
    [[ ! -e $file ]] || fail "dave 原本的設定仍在：$file"
  done
  for file in "${runs[@]}"; do
    grep -qxF '警告：重設 dave 的 VS Code 設定，將刪除全部內容：/home/dave/.config/Code /home/dave/.vscode' "$file" ||
      fail "$file 沒有警告重設 dave 的設定"
    grep -q '^警告：重設 dave 的 Markdown 預覽樣式' "$file" || fail "$file 沒有警告覆寫 dave 的預覽樣式"
  done
  ;;
replace-font) [[ ! -e $font_directory/old.ttf ]] || fail "舊的字型仍在" ;;
esac

# 6. 從選單開啟
if [[ $stage == login ]]; then
  grep -q '^window: .*Visual Studio Code' "$out/login-rdp.txt" ||
    fail "沒有出現 VS Code 的視窗；實際的輸出：$(<"$out/login-rdp.txt")"
fi
