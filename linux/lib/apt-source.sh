# shellcheck shell=bash
# 第三方套件庫：簽章金鑰固定指紋。在 lib/common.sh 與 lib/system.sh 之後載入，不單獨執行。
# 只供 Ubuntu（amd64）。MUST NOT 放在條件式或 || 的左邊呼叫（set -e 會失效）。

# 唯一的定義：<名稱>|<來源>|<金鑰網址>|<主金鑰指紋>
_provision_apt_source_table=(
  'mozilla|https://packages.mozilla.org/apt mozilla main|https://packages.mozilla.org/apt/repo-signing-key.gpg|35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3'
  'google-chrome|https://dl.google.com/linux/chrome/deb/ stable main|https://dl.google.com/linux/linux_signing_key.pub|EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796'
  'vscode|https://packages.microsoft.com/repos/code stable main|https://packages.microsoft.com/keys/microsoft.asc|BC528686B50D79E339D3721CEB3E94ADBE1229CF'
  'lens|https://downloads.k8slens.dev/apt/debian stable main|https://downloads.k8slens.dev/keys/gpg|958F4ED752DE9C0FE68C177A666A7D882011D3CE'
)

# 單元測試改成暫存目錄
_provision_apt_source_etc=/etc/apt

# 印出名稱對應的那一行
_provision_apt_source_row() {
  local row
  for row in "${_provision_apt_source_table[@]}"; do
    if [[ ${row%%|*} == "$1" ]]; then
      printf '%s\n' "$row"
      return 0
    fi
  done
  provision_die "不認得的套件來源：$1"
}

# provision_apt_source_check_key <名稱> <金鑰檔>：檔案必須剛好含一把主金鑰，且指紋是固定的值
provision_apt_source_check_key() {
  local name=$1 file=$2 row expected home listed actual
  row=$(_provision_apt_source_row "$name") || exit 1
  expected=${row##*|}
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
    provision_die "$name 套件來源的簽章金鑰不符：預期 $expected，實際 ${actual:-讀不出指紋}"
}

# 印出來源檔啟用中的套件庫網址；.list 是一行一筆，.sources 是以空行分段的欄位
_provision_apt_source_uris() {
  if [[ $1 == *.sources ]]; then
    awk '
      function finish() { if (enabled) printf "%s", uris; uris = ""; enabled = 1; field = "" }
      function add(value,   count, parts, i) {
        count = split(value, parts, /[ \t\r]+/)
        for (i = 1; i <= count; i++) if (parts[i] != "") uris = uris parts[i] "\n"
      }
      BEGIN { enabled = 1 }
      /^#/ { next }
      /^[ \t\r]*$/ { finish(); next }
      /^[ \t]/ { if (field == "uris") add($0); next }
      {
        colon = index($0, ":")
        field = tolower(substr($0, 1, colon - 1))
        value = substr($0, colon + 1)
        if (field == "uris") add(value)
        if (field == "enabled" && tolower(value) ~ /^[ \t]*(no|false|off|0)[ \t\r]*$/) enabled = 0
      }
      END { finish() }
    ' "$1"
  else
    sed -nE 's/#.*//; s/^[[:space:]]*deb(-src)?[[:space:]]+(\[[^]]*\][[:space:]]*)?([^[:space:]]+).*/\3/p' "$1"
  fi
}

# 其他來源檔已有同一個套件庫時停止；http 與 https、有無尾端斜線都視為相同
_provision_apt_source_check_duplicate() {
  local name=$1 wanted=$2 own file uris uri other
  local -a targets=("$wanted")
  own=$_provision_apt_source_etc/sources.list.d/provision-$name.list
  # Chrome 套件自行加入的是另一個網址
  [[ $name != google-chrome ]] || targets+=(https://dl.google.com/linux/chrome-stable/deb/)
  for file in "$_provision_apt_source_etc/sources.list" \
    "$_provision_apt_source_etc"/sources.list.d/*.list "$_provision_apt_source_etc"/sources.list.d/*.sources; do
    [[ -f $file && $file != "$own" ]] || continue
    uris=$(_provision_apt_source_uris "$file") || provision_die "無法讀取 $file"
    while IFS= read -r uri; do
      for other in "${targets[@]}"; do
        other=${other#*://}
        [[ ${uri#*://} =~ ^"${other%/}"/*$ ]] || continue
        provision_die "$file 已有同一個套件庫（$uri），沒有做任何改動；確認不需要後移除該來源，再執行一次"
      done
    done <<<"$uris"
  done
}

# provision_apt_source_check <名稱>：其他來源檔已有同一個套件庫時停止；不改動系統。
# provision_apt_source_add 也會檢查，但腳本在加入來源之前還有其他改動時，要先呼叫這個
provision_apt_source_check() {
  local row source
  row=$(_provision_apt_source_row "$1") || exit 1
  IFS='|' read -r _ source _ <<<"$row"
  _provision_apt_source_check_duplicate "$1" "${source%% *}"
}

# 失敗或中斷時把來源與金鑰還原成原本的檔案，原本沒有的就刪除
_provision_apt_source_restore() {
  local work=$1 target backup
  shift
  for target in "$@"; do
    backup=$work/backup-${target##*.}
    if [[ -e $backup ]]; then
      cp -p "$backup" "$target"
    else
      rm -f "$target"
    fi
  done
}

# provision_apt_source_add <名稱>：放入金鑰與來源並更新套件清單；PROVISION_CHANGED 為 1 或 0
provision_apt_source_add() {
  local name=$1 row source url timeout package work changed=0
  local -a packages=(ca-certificates curl gnupg)
  row=$(_provision_apt_source_row "$name") || exit 1
  IFS='|' read -r _ source url _ <<<"$row"
  provision_apt_source_check "$name"
  timeout=$(provision_value PROVISION_WAIT_TIMEOUT) || exit 1
  for package in "${packages[@]}"; do
    _provision_is_installed "$package" || changed=1
  done
  provision_install "${packages[@]}"

  work=$(mktemp -d)
  (
    key=$_provision_apt_source_etc/keyrings/provision-$name.asc
    list=$_provision_apt_source_etc/sources.list.d/provision-$name.list
    writing=false
    trap '[[ -e $work/done ]] || { ! $writing || _provision_apt_source_restore "$work" "$key" "$list"; rm -rf "$work"; }' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    # 每次都重新下載：主金鑰不變，子金鑰會更換
    curl -fsSL --retry 3 --connect-timeout 30 --max-time 300 -o "$work/download" "$url" ||
      provision_die "下載簽章金鑰失敗：$url"
    # .asc 的內容必須是 armor；二進位的金鑰轉換後再比對要放入的檔案
    if grep -q -e '-----BEGIN PGP PUBLIC KEY BLOCK-----' "$work/download"; then
      mv "$work/download" "$work/key"
    else
      {
        printf -- '-----BEGIN PGP PUBLIC KEY BLOCK-----\n\n'
        base64 -w 64 "$work/download"
        printf -- '-----END PGP PUBLIC KEY BLOCK-----\n'
      } >"$work/key"
    fi
    provision_apt_source_check_key "$name" "$work/key"

    [[ ! -e $key ]] || cp -p "$key" "$work/backup-asc"
    [[ ! -e $list ]] || cp -p "$list" "$work/backup-list"
    writing=true
    provision_write_file "$key" 0644 <"$work/key"
    ((PROVISION_CHANGED == 0)) || : >"$work/changed"
    provision_write_file "$list" 0644 <<<"deb [arch=amd64 signed-by=$key] $source"
    ((PROVISION_CHANGED == 0)) || : >"$work/changed"

    # 清單的鎖不適用 DPkg::Lock::Timeout，所以在時限內重試
    deadline=$((SECONDS + timeout))
    until provision_apt_get "$timeout" -o APT::Update::Error-Mode=any update; do
      ((SECONDS + 5 < deadline)) || provision_die "更新套件清單失敗，已還原 $name 的套件來源"
      sleep 5
    done
    : >"$work/done"
  )
  [[ -e $work/done ]] || exit 1
  [[ ! -e $work/changed ]] || changed=1
  rm -rf "$work"
  # shellcheck disable=SC2034 # 由載入的腳本使用
  PROVISION_CHANGED=$changed
}
