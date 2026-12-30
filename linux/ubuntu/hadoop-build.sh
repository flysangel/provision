#!/usr/bin/env bash
# provision:summary 安裝編譯 Hadoop 原生程式碼所需的工具與開發函式庫
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

java8=/usr/lib/jvm/java-8-openjdk-amd64

packages=(
  # 建置工具
  maven ant build-essential autoconf automake libtool cmake pkg-config git
  # 必要的函式庫
  zlib1g-dev libssl-dev libsasl2-dev libboost-dev libboost-date-time-dev
  protobuf-compiler libprotobuf-dev libprotoc-dev libtirpc-dev
  # 壓縮與選用功能
  libsnappy-dev bzip2 libbz2-dev libzstd-dev libisal-dev libpmem-dev
  fuse libfuse-dev libcurl4-openssl-dev doxygen
)

# 在 / 以暫時的 HOME 執行，不受呼叫端的目錄、家目錄設定與 Java 變數影響
check_tool() {
  local output
  output=$(cd / && env -u JAVA_HOME -u JAVA_TOOL_OPTIONS -u _JAVA_OPTIONS -u JDK_JAVA_OPTIONS \
    -u MAVEN_OPTS -u MAVEN_ARGS -u ANT_HOME -u ANT_OPTS -u ANT_ARGS HOME="$home" "$@" 2>&1 </dev/null) ||
    provision_die "無法執行 $*：$output"
  printf '%s\n' "$output"
}

provision_require_root
provision_no_args "$@"

# 編譯需要 JDK 8；先安裝也避免 maven 另外帶入系統預設的 JRE
provision_run ubuntu/openjdk-8.sh

changed=false
for package in "${packages[@]}"; do
  _provision_is_installed "$package" || changed=true
done
provision_install "${packages[@]}"

home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
output=$(check_tool mvn --version)
# 22.04 的 Maven 一律在前後加上顏色控制碼，所以只取版本的部分
[[ $output =~ Apache\ Maven\ ([0-9][0-9A-Za-z.-]*) ]] || provision_die "讀不出 Maven 的版本：$output"
maven=${BASH_REMATCH[1]}
check_tool ant -version >/dev/null
check_tool gcc --version >/dev/null
check_tool cmake --version >/dev/null
output=$(check_tool protoc --version)
protoc=$(sed -n 's/^libprotoc \([^ ]*\).*/\1/p' <<<"$output")
[[ -n $protoc ]] || provision_die "讀不出 protoc 的版本：$output"

summary="${#packages[@]} 個套件，Maven $maven、protoc $protoc"
if $changed; then
  provision_ok "已安裝 Hadoop 建置工具（$summary）"
else
  provision_skip "Hadoop 建置工具都已安裝（$summary）"
fi

default=$(readlink -f /usr/bin/java) || provision_die "沒有 /usr/bin/java"
if [[ $default != "$java8"/* ]]; then
  echo "注意：預設的 java 不是 8，編譯 Hadoop 前請設定 JAVA_HOME=$java8"
fi
