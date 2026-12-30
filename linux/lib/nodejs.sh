# shellcheck shell=bash
# Node.js 的共用函式。在 lib/system.sh 之後載入，不單獨執行。

# 兩個發行版共用的主版；以 Alpine 穩定版提供的為準
PROVISION_NODEJS_MAJOR=26

# 套件放置 node 的目錄；只有單元測試會改它
_provision_nodejs_bin=/usr/bin

# 印出要做的動作，或在 PATH 中先找到別處的 node 時停止；不改動系統。
#   install         沒有 node，安裝目標主版與 npm
#   skip            已是目標主版且有 npm
#   npm             已是目標主版，只補上 npm
#   replace <版本>  /usr/bin/node 是別的主版，更換；讀不出版本時是「無法判斷」
# npm 在別處時視為已有：npm 可以更新自己而放在別的目錄，使用者執行的也是那一份
provision_nodejs_action() {
  local node directory expected version
  # 剛安裝或移除過時，Bash 記住的位置可能已經不對
  hash -r
  node=$(type -P node) || node=
  if [[ -z $node ]]; then
    echo install
    return
  fi

  # 只解析目錄：/bin 或 /usr/sbin 可能是 /usr/bin 的連結，但別處指向 /usr/bin/node 的連結仍算別處
  directory=${node%/*}
  directory=$(CDPATH='' cd -P -- "${directory:-/}" && pwd -P) || directory=
  expected=$(CDPATH='' cd -P -- "$_provision_nodejs_bin" && pwd -P) || expected=
  [[ -n $directory && $directory == "$expected" ]] ||
    provision_die "PATH 中先找到的 node 是 $node，不是 $_provision_nodejs_bin/node；請先移除它或調整 PATH"

  version=$(unset NODE_OPTIONS && "$node" --version 2>/dev/null) || version=
  if [[ ! $version =~ ^v([0-9]+)\.[0-9]+\.[0-9]+ ]]; then
    echo "replace 無法判斷"
  elif [[ ${BASH_REMATCH[1]} != "$PROVISION_NODEJS_MAJOR" ]]; then
    echo "replace ${version#v}"
  elif type -P npm >/dev/null; then
    echo skip
  else
    echo npm
  fi
}

# provision_nodejs_check_key <金鑰檔>：檔案必須剛好含一把主金鑰，且指紋是固定的值
provision_nodejs_check_key() {
  local file=$1 expected=6F71F525282841EEDAF851B42F59B5F99B1BE0B4 home listed actual
  # 使用暫時的家目錄，不在 root 的家目錄留下檔案
  home=$(mktemp -d)
  listed=$(gpg --homedir "$home" --batch --show-keys --with-colons "$file" 2>/dev/null) || listed=
  rm -rf "$home"
  # 主金鑰的指紋是 pub 之後的第一個 fpr；子金鑰的 fpr 不列入
  actual=$(awk -F: '
    $1 == "pub" || $1 == "sec" { primary = 1; next }
    $1 == "fpr" && primary { printf "%s%s", separator, $10; separator = " "; primary = 0 }
  ' <<<"$listed")
  [[ $actual == "$expected" ]] ||
    provision_die "NodeSource 套件來源的簽章金鑰不符：預期 $expected，實際 ${actual:-讀不出指紋}"
}

# _provision_nodejs_npm <暫時的家目錄> <npm 的參數>...
# npm 會合併環境變數、使用者、專案與全域的設定，所以清空環境並換掉家目錄與工作目錄，只留下全域的值
_provision_nodejs_npm() (
  home=$1
  shift
  cd "$home" || exit 1
  # 設定檔必須讓所有使用者都能讀取
  umask 022
  env -i PATH="$PATH" HOME="$home" npm_config_update_notifier=false npm "$@"
)

# 關閉 npm 的 fund 與 audit 訊息，已關閉就不寫入，最後讀回；PROVISION_CHANGED 為 1 或 0
provision_nodejs_npm_config() {
  local expected=$'fund=false\naudit=false' home current output file mode changed=0
  home=$(mktemp -d)
  current=$(_provision_nodejs_npm "$home" config get --location=global fund audit 2>/dev/null) || current=
  if [[ $current != "$expected" ]]; then
    output=$(_provision_nodejs_npm "$home" config set --location=global fund=false audit=false 2>&1) || {
      rm -rf "$home"
      provision_die "寫入 npm 的全域設定失敗：$output"
    }
    changed=1
    current=$(_provision_nodejs_npm "$home" config get --location=global fund audit 2>/dev/null) || current=
  fi
  file=$(_provision_nodejs_npm "$home" config get --location=global globalconfig 2>/dev/null) || file=
  rm -rf "$home"
  if [[ $current != "$expected" ]]; then
    current=${current:-讀不出設定}
    provision_die "npm 的全域設定不符：預期 ${expected//$'\n'/ }，實際 ${current//$'\n'/ }"
  fi
  # npm 寫入後把這個檔案設為 0666，不受 umask 影響；一般使用者能改寫它，就能更換 root 使用的套件來源
  mode=$(stat -c %a "$file" 2>/dev/null) || provision_die "找不到 npm 的全域設定檔：${file:-讀不出位置}"
  if ((8#$mode & 8#022)); then
    chmod go-w "$file" || provision_die "無法收回 $file 的寫入權限"
    changed=1
  fi
  # shellcheck disable=SC2034 # 由載入的腳本使用
  PROVISION_CHANGED=$changed
}
