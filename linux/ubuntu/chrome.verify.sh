#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

# 內容的指紋；檔案不存在時失敗
digest() {
  cat "$@" | sha256sum | cut -d' ' -f1
}

is_installed() {
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

case=$PROVISION_TEST_CASE
out=$PROVISION_TEST_OUTPUT
first=$out/run-1.txt
second=$out/run-2.txt
runs=("$out"/run-*.txt)
saved=/var/lib/provision-case
flag=--ignore-certificate-errors
defaults=/etc/default/google-chrome
list=/etc/apt/sources.list.d/provision-google-chrome.list
key=/etc/apt/keyrings/provision-google-chrome.asc
policy=/etc/opt/chrome/policies/managed/provision.json
entries=(google-chrome.desktop com.google.Chrome.desktop)
copies=("${entries[@]/#//usr/local/share/applications/}")

# 1. 預期失敗的案例
if [[ $case == bad-value || $case == bad-fingerprint ]]; then
  absent=("$list" "$key" "$policy" "${copies[@]}")
  message='PROVISION_CHROME_IGNORE_CERT_ERRORS 只接受 yes'
  if [[ $case == bad-value ]]; then
    absent+=("$defaults")
  else
    message="google-chrome 套件來源的簽章金鑰不符：預期 $(printf '%040d' 0)，實際 EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796"
  fi
  for file in "${runs[@]}"; do
    grep -qxF "錯誤：$message" "$file" || fail "$file 沒有說明原因：$message"
    ! grep -q '^成功：' "$file" || fail "$file 不應回報成功"
  done
  for file in "${absent[@]}"; do
    [[ ! -e $file ]] || fail "留下了 $file"
  done
  ! is_installed google-chrome-stable || fail "不應安裝 Chrome"
  echo "state: sources=$(find /etc/apt/sources.list.d -type f | sort | sha256sum)"
  exit
fi

# 2. 套件與輸出
is_installed google-chrome-stable || fail "沒有安裝 google-chrome-stable"
version=$(dpkg-query -W -f '${Version}' google-chrome-stable)
echo "state: version=$version"
grep -qxF "成功：已設定 Google Chrome $version" "$first" || fail "第一次執行沒有回報成功與版本"
if [[ -e $second ]]; then
  if [[ $case == reset ]]; then
    grep -qxF "成功：已設定 Google Chrome $version" "$second" || fail "第二次重設沒有回報成功與版本"
  else
    ! grep -q '^成功：' "$second" || fail "第二次執行沒有改動，卻回報成功"
    grep -qxF "略過：Google Chrome $version 已是預期的狀態" "$second" || fail "第二次執行沒有標明略過與版本"
  fi
fi

# 3. 套件來源：只有 provision 的來源檔指向 Google
cmp "$defaults" - <<'EOF' >&2 || fail "$defaults 的內容不符"
repo_add_once="false"
repo_reenable_on_distupgrade="false"
EOF
sources=$(grep -rlsF dl.google.com /etc/apt/sources.list /etc/apt/sources.list.d) || true
[[ $sources == "$list" ]] || fail "指向 dl.google.com 的來源檔不符：${sources:-沒有}"
[[ $(<"$list") == "deb [arch=amd64 signed-by=$key] https://dl.google.com/linux/chrome/deb/ stable main" ]] ||
  fail "$list 的內容不符：$(<"$list")"
[[ -s $key ]] || fail "沒有 $key"
echo "state: sources=$(digest "$defaults" "$list" "$key")"

# 4. 受管原則：內容與規格的清單相同，且一般使用者讀得到
cmp "$policy" - <<'EOF' >&2 || fail "$policy 的內容不符"
{
  "DefaultBrowserSettingEnabled": true,
  "MetricsReportingEnabled": false,
  "PromotionsEnabled": false,
  "HideWebStoreIcon": true,
  "ExtensionInstallForcelist": [
    "bgnkhhnnamicmpeenaelnjfhikgbkllg"
  ]
}
EOF
[[ $(stat -c '%U %a' "$policy") == 'root 644' ]] || fail "$policy 的擁有者或權限不符"
runuser -u nobody -- cat "$policy" >/dev/null || fail "一般使用者讀不到 $policy"
echo "state: policy=$(digest "$policy")"

# 5. 選單項目的憑證旗標
for name in "${entries[@]}"; do
  package=/usr/share/applications/$name
  copy=/usr/local/share/applications/$name
  grep -q '^Exec=' "$package" || fail "選單沒有 $package"
  ! grep -qF -e "$flag" "$package" || fail "套件的 $package 被更動"
  if [[ $case != ignore-cert ]]; then
    [[ ! -e $copy ]] || fail "不應有 $copy"
    continue
  fi
  [[ -f $copy && $(stat -c %a "$copy") == 644 ]] || fail "沒有 $copy，或權限不符"
  # 每一個 Exec 都在程式之後帶有旗標，其他內容與套件的檔案相同
  ! grep '^Exec=' "$copy" | grep -Ev "^Exec=/[^ ]+ $flag( |\$)" >&2 || fail "$copy 有沒帶旗標的 Exec"
  [[ $(sed "s/^\(Exec=[^ ]*\) $flag/\1/" "$copy") == "$(<"$package")" ]] || fail "$copy 與套件的內容不同"
  echo "state: $name=$(digest "$copy")"
done
for file in "${runs[@]}"; do
  if [[ $case == ignore-cert ]]; then
    grep -q '^警告：.*不再檢查網站憑證.*恢復檢查' "$file" || fail "$file 沒有警告憑證與恢復的方式"
  else
    ! grep -q '^警告：.*憑證' "$file" || fail "$file 不應警告憑證"
  fi
done
restored='說明：從選單開啟的 Chrome 已恢復檢查網站憑證'
if [[ $case == restore-cert ]]; then
  grep -qxF "$restored" "$first" || fail "沒有說明已恢復檢查"
else
  ! grep -qxF "$restored" "$first" || fail "沒有移除旗標，卻說明已恢復"
fi
[[ ! -e $second ]] || ! grep -qxF "$restored" "$second" || fail "第二次執行沒有移除旗標，卻說明已恢復"

# 6. 使用者的預設設定
# has_defaults <使用者>：First Run 存在且屬於本人
has_defaults() {
  local file="/home/$1/.config/google-chrome/First Run"
  [[ -f $file && $(stat -c %U "$file") == "$1" ]] || fail "$1 沒有預設設定"
}

case $case in
settings)
  diff -r "$saved/dave" /home/dave/.config/google-chrome >&2 || fail "dave 的設定被更動"
  has_defaults erin
  for file in "${runs[@]}"; do
    grep -qxF '略過：dave 已有 Chrome 的設定，不更動' "$file" || fail "$file 沒有標明略過 dave"
  done
  ! grep -q '^略過：erin ' "$first" || fail "第一次執行不應略過 erin"
  ;;
reset)
  has_defaults dave
  has_defaults erin
  [[ $(find /home/dave/.config/google-chrome -mindepth 1) == '/home/dave/.config/google-chrome/First Run' ]] ||
    fail "重設後仍有 dave 原本的內容"
  for file in "${runs[@]}"; do
    grep -qxF '警告：重設 dave 的 Chrome 設定，將刪除全部內容：/home/dave/.config/google-chrome' "$file" ||
      fail "$file 沒有警告重設 dave 的設定"
  done
  ;;
desktop) has_defaults bigred ;;
esac
if [[ $case == settings || $case == reset ]]; then
  echo "state: settings=$(find /home/{dave,erin}/.config/google-chrome -type f -exec sha256sum {} + | sort | sha256sum)"
fi

[[ $PROVISION_TEST_STAGE == login ]] || exit 0

# 7. 從選單開啟、逐項讀回原則、擋下自簽憑證的網站
login=$out/login-rdp.txt
expect() {
  grep -Eqx -- "$1" "$login" || fail "$2；實際的輸出：$(cat "$login")"
}
expect 'window: .*Google Chrome' "從選單開啟後沒有 Chrome 的視窗"
for line in DefaultBrowserSettingEnabled=true MetricsReportingEnabled=false PromotionsEnabled=false \
  HideWebStoreIcon=true ExtensionInstallForcelist=bgnkhhnnamicmpeenaelnjfhikgbkllg; do
  expect "policy: $line OK" "Chrome 沒有套用原則 $line"
done
# 帶旗標時讀得到網頁，沒有旗標時的失敗才是憑證造成的
expect 'control title: provision-case-page' "對照的測試讀不到網頁"
expect 'page error: net::ERR_CERT_AUTHORITY_INVALID' "自簽憑證的網站沒有因憑證被擋下"
expect 'page title: .+' "沒有讀到被擋下的頁面"
! grep -qx 'page title: provision-case-page' "$login" || fail "自簽憑證的網站沒有被擋下"
