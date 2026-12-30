#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
config=/etc/pip.conf

home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT

# 只留下全系統的設定，也不在家目錄與系統的 Python 目錄留下檔案
clean() (
  cd /
  env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME="$home" LC_ALL=C.UTF-8 PYTHONDONTWRITEBYTECODE=1 "$@"
)

# expect_text <檔案> <整行的內容>
expect_text() {
  grep -qxF "$2" "$1" || fail "$1 沒有這一行：$2"
}

for package in python3 python3-pip python3-venv python3-dev python-is-python3 build-essential libssl-dev libffi-dev; do
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$package" 2>/dev/null) == installed ]] || fail "沒有安裝 $package"
  echo "state: $package=$(dpkg-query -W -f '${Version}' "$package")"
done

python=$(clean sh -c 'python --version') || fail "sh 無法執行 python"
[[ $python == "Python 3."* ]] || fail "python 不是 Python 3：$python"
pip=$(clean sh -c 'pip --version') || fail "sh 無法執行 pip"
pip=$(awk '{ print $2 }' <<<"$pip")
[[ -n $pip ]] || fail "讀不出 pip 的版本"

expected=(
  global.timeout=60
  global.index-url=https://pypi.org/simple
)
stdlib=$(clean python3 -c 'import sysconfig; print(sysconfig.get_path("stdlib"))') || fail "讀不出標準函式庫的位置"
if [[ $PROVISION_TEST_PLATFORM == ubuntu-22.04 ]]; then
  [[ ! -e $stdlib/EXTERNALLY-MANAGED ]] || fail "22.04 不應有 $stdlib/EXTERNALLY-MANAGED"
  expected+=(global.require-virtualenv=true)
  reason='Could not find an activated virtualenv'
else
  [[ -e $stdlib/EXTERNALLY-MANAGED ]] || fail "沒有 $stdlib/EXTERNALLY-MANAGED"
  reason='externally-managed-environment'
fi
if [[ $PROVISION_TEST_CASE == existing-config ]]; then
  # 與 python3.setup.sh 寫入的相同；原有的 timeout 必須被取代
  expected+=(global.disable-pip-version-check=true install.no-compile=true)
fi

for setting in "${expected[@]}"; do
  key=${setting%%=*}
  value=$(clean pip config --global get "$key") || fail "讀不出 pip 的 $key"
  [[ $value == "${setting#*=}" ]] || fail "pip 的 $key 是 $value，應為 ${setting#*=}"
done

# 直接讀檔案，確認沒有少了或多了設定
actual=$(awk '
  /^\[.*\]$/ { section = substr($0, 2, length($0) - 2); next }
  / = / { at = index($0, " = "); print section "." substr($0, 1, at - 1) "=" substr($0, at + 3) }
' "$config" | LC_ALL=C sort)
wanted=$(printf '%s\n' "${expected[@]}" | LC_ALL=C sort)
[[ $actual == "$wanted" ]] || fail "$config 的設定不符：$actual"
[[ $(stat -c '%U %a' "$config") == 'root 644' ]] || fail "$config 的擁有者或權限不符"
echo "state: pip-conf=$(sha256sum <"$config")"

# 每次驗證都必須相同，所以登入時嘗試的安裝沒有改變系統的套件
listed=$(clean pip list --format=freeze --disable-pip-version-check) || fail "無法列出系統的 Python 套件"
[[ -n $listed ]] || fail "系統的 Python 套件清單是空的"
echo "state: pip-list=$(sha256sum <<<"$listed")"

first=$out/run-1.txt
second=$out/run-2.txt
expect_text "$first" "成功：已安裝 $python 與 pip $pip"
expect_text "$first" "成功：已寫入全系統 pip 設定"
if [[ -e $second ]]; then
  expect_text "$second" "略過：$python 與 pip $pip 已安裝"
  expect_text "$second" "略過：全系統 pip 設定已是預期內容"
  ! grep '^成功：' "$second" >&2 || fail "沒有改動，不應回報成功"
fi

# expect_login <檔案> <拒絕的次數> <標記>...
# 42 由 shell 或 Python 計算，輸入的命令回顯時不會出現；另外比對拒絕的原因，才不會把網路錯誤當成拒絕
expect_login() {
  local file=$1 refusals=$2 mark count
  shift 2
  for mark in "$@"; do
    grep -qF "$mark" "$file" || {
      cat "$file" >&2
      fail "登入沒有通過檢查：$mark"
    }
  done
  count=$(grep -cF "$reason" "$file") || count=0
  ((count >= refusals)) || {
    cat "$file" >&2
    fail "$file 應有 $refusals 次因「$reason」被拒絕，實際 $count 次"
  }
}

if [[ $PROVISION_TEST_STAGE == login ]]; then
  expect_login "$out/login-console.txt" 2 commands-42 refused-user-42 refused-plain-42 extension-42-so
  expect_login "$out/login-system.txt" 1 refused-root-42
  for directory in /home/casedev/.local/lib /root/.local/lib; do
    found=$(find "$directory" -iname 'markupsafe*' 2>/dev/null) || found=
    [[ -z $found ]] || fail "套件被安裝到虛擬環境以外：$found"
  done
fi
