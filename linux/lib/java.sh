# shellcheck shell=bash
# OpenJDK 腳本的共用函式。在 lib/system.sh 之後載入，不單獨執行。

# 系統預設的 java 與相關位置；只有單元測試會改成別的值
_provision_java_bin=/usr/bin/java
_provision_java_alternative=/etc/alternatives/java
_provision_java_jvm=/usr/lib/jvm

_provision_java_is_alpine() {
  [[ -f /etc/alpine-release ]]
}

# 印出系統預設的 java 的實際路徑；沒有或連結已失效時不印出任何內容。不看呼叫端的 PATH
provision_java_default() {
  local path
  path=$(readlink -f "$_provision_java_bin" 2>/dev/null) || return 0
  [[ ! -f $path || ! -x $path ]] || printf '%s\n' "$path"
}

# _provision_java_home <java 的實際路徑>：印出 JDK 目錄；不在 JDK 目錄內時不印出任何內容
_provision_java_home() {
  local home=${1%/bin/java}
  [[ $home != "$1" ]] || return 0
  # OpenJDK 8 的 java 在 jre/bin，其他命令在 bin
  home=${home%/jre}
  case $home in
  # 這些目錄放的是各種程式，不能當成 JDK 目錄
  '' | /usr | /usr/local) ;;
  *) printf '%s\n' "$home" ;;
  esac
}

# 安裝另一版之前固定目前的預設；沒有預設時什麼都不做，無法固定時在改動系統前停止
provision_java_hold() {
  local java
  java=$(provision_java_default)
  [[ -n $java ]] || return 0
  if _provision_java_is_alpine; then
    _provision_java_hold_alpine "$java"
  else
    _provision_java_hold_ubuntu "$java"
  fi
  [[ $(provision_java_default) == "$java" ]] || provision_die "固定預設的 java 時，它不再是 $java"
}

# java-common 每次都重算 default-jvm，只有 forced-jvm 能固定它
_provision_java_hold_alpine() {
  local java=$1 home forced=$_provision_java_jvm/forced-jvm
  home=$(_provision_java_home "$java")
  # 手動放置的 java 不能以 forced-jvm 固定，安裝後可能被套件的檔案取代
  [[ ${home%/*} == "$_provision_java_jvm" ]] ||
    provision_die "預設的 java 是 $java，不在 $_provision_java_jvm 內，無法固定；請先移除它"
  # 相對連結，與 default-jvm 在同一個目錄；只有 JRE 8 時，java 可能只在 jre/bin
  [[ -x $forced/bin/java || -x $forced/jre/bin/java ]] || ln -sfnT "${home##*/}" "$forced" || provision_die "無法建立 $forced"
  # 既有的有效連結不改；它指向別版時，安裝會使預設改變，所以先停止
  [[ $(readlink -f "$forced") == "$home" ]] ||
    provision_die "$forced 指向的不是目前的預設 $home；請先修改它，或執行 apk fix --reinstall java-common 套用它"
}

_provision_java_selections() {
  update-alternatives --get-selections || provision_die "無法讀取 alternatives"
}

# 自動模式會改選較新的版本，所以把值在同一個 JDK 目錄內的項目都改為手動模式；slave 會跟著 master
_provision_java_hold_ubuntu() {
  local java=$1 home selections name mode value target
  local -A pinned=()
  # 手動放置的一般檔案：update-alternatives 不會以連結取代它，不需要固定
  [[ -L $_provision_java_bin ]] || return 0
  # 手動建立的連結會在安裝時被取代，也無法固定
  [[ $(readlink "$_provision_java_bin") == "$_provision_java_alternative" ]] ||
    provision_die "$_provision_java_bin 不是由 update-alternatives 管理，無法固定；" \
      "請先以 update-alternatives --install 登記 $java，或移除這個連結"

  home=$(_provision_java_home "$java")
  selections=$(_provision_java_selections)
  while read -r name mode value; do
    [[ -n $name ]] || continue
    # java 不在 JDK 目錄內時只固定它自己；登記的值可能經過連結，所以比對實際路徑
    if [[ $name != java ]]; then
      target=$(readlink -f "$value" 2>/dev/null) || continue
      [[ -n $home && $target == "$home"/* ]] || continue
    fi
    pinned[$name]=$value
    [[ $mode == manual ]] || update-alternatives --set "$name" "$value" >/dev/null ||
      provision_die "無法固定 $name：$value"
  done <<<"$selections"
  [[ -n ${pinned[java]:-} ]] || provision_die "update-alternatives 沒有 java 的項目，無法固定 $java"

  selections=$(_provision_java_selections)
  while read -r name mode value; do
    [[ -n $name && -n ${pinned[$name]:-} ]] || continue
    [[ $mode == manual && $value == "${pinned[$name]}" ]] || provision_die "沒有固定 $name：${pinned[$name]}"
    unset "pinned[$name]"
  done <<<"$selections"
  ((${#pinned[@]} == 0)) || provision_die "沒有固定：${!pinned[*]}"
}

# provision_java_confirm <開始時的預設>：確認預設可以執行且沒有改變，再印出它；開始時沒有預設就給空字串
provision_java_confirm() {
  local before=$1 java output note=''
  java=$(provision_java_default)
  [[ -n $java ]] || provision_die "沒有可用的預設 java"
  if [[ -n $before ]]; then
    [[ $java == "$before" ]] || provision_die "預設的 java 由 $before 變成 $java"
    note='，沒有更動'
  fi
  # 這些變數會讓 java 多印出它們的內容
  output=$(env -u JAVA_TOOL_OPTIONS -u _JAVA_OPTIONS -u JDK_JAVA_OPTIONS "$java" -version 2>&1) ||
    provision_die "預設的 java 無法執行：$java"
  [[ $output =~ version\ \"([^\"]+)\" ]] || provision_die "讀不出預設的 java 的版本：$java"
  printf '預設的 java：%s（%s）%s\n' "$java" "${BASH_REMATCH[1]}" "$note"
}
