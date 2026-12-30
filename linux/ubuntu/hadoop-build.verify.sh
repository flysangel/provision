#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
java8=/usr/lib/jvm/java-8-openjdk-amd64
note="注意：預設的 java 不是 8，編譯 Hadoop 前請設定 JAVA_HOME=$java8"

# 依 data-model.md「Hadoop 建置套件」逐項列出，不讀受測腳本
packages=(
  maven ant build-essential autoconf automake libtool cmake pkg-config git
  zlib1g-dev libssl-dev libsasl2-dev libboost-dev libboost-date-time-dev
  protobuf-compiler libprotobuf-dev libprotoc-dev libtirpc-dev
  libsnappy-dev bzip2 libbz2-dev libzstd-dev libisal-dev libpmem-dev
  fuse libfuse-dev libcurl4-openssl-dev doxygen
)

home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT

run_tool() {
  (cd / && env -u JAVA_HOME -u JAVA_TOOL_OPTIONS -u _JAVA_OPTIONS -u JDK_JAVA_OPTIONS \
    -u MAVEN_OPTS -u MAVEN_ARGS -u ANT_HOME -u ANT_OPTS -u ANT_ARGS HOME="$home" "$@" 2>&1 </dev/null)
}

missing=()
for package in "${packages[@]}" openjdk-8-jdk; do
  [[ $(dpkg-query -W -f '${db:Status-Status}' "$package" 2>/dev/null) == installed ]] || missing+=("$package")
done
((${#missing[@]} == 0)) || fail "沒有安裝：${missing[*]}"

output=$(run_tool mvn --version) || fail "無法執行 mvn：$output"
# 22.04 的 Maven 一律在前後加上顏色控制碼，所以只取版本的部分
[[ $output =~ Apache\ Maven\ ([0-9][0-9A-Za-z.-]*) ]] || fail "讀不出 Maven 的版本：$output"
maven=${BASH_REMATCH[1]}
output=$(run_tool ant -version) || fail "無法執行 ant：$output"
output=$(run_tool gcc --version) || fail "無法執行 gcc：$output"
output=$(run_tool cmake --version) || fail "無法執行 cmake：$output"
output=$(run_tool protoc --version) || fail "無法執行 protoc：$output"
protoc=$(sed -n 's/^libprotoc \([^ ]*\).*/\1/p' <<<"$output")
[[ -n $protoc ]] || fail "讀不出 protoc 的版本：$output"

default=$(readlink -f /usr/bin/java) || fail "沒有 /usr/bin/java"

case $PROVISION_TEST_CASE in
default)
  [[ $default == "$java8"/* ]] || fail "預設的 java 不是 8：$default"
  for file in "$out"/run-*.txt; do
    ! grep -xF "$note" "$file" >&2 || fail "$file：預設是 8，不應提示 JAVA_HOME"
  done
  ;;
other-java)
  # 由前置腳本保存的是安裝前的預設，也就是另一版的 java
  saved=$(</var/lib/provision-case/java)
  [[ $default == "$saved" ]] || fail "預設的 java 由 $saved 變成 $default"
  for file in "$out"/run-*.txt; do
    grep -qxF "$note" "$file" || fail "$file 沒有提示設定 JAVA_HOME"
  done
  output=$(run_tool env JAVA_HOME="$java8" mvn --version) || fail "無法以 JDK 8 執行 mvn：$output"
  grep -q '^Java version: 1\.8\.' <<<"$output" || fail "指定 JAVA_HOME 後 mvn 不是使用 Java 8：$output"
  ;;
*) fail "不認得的案例：$PROVISION_TEST_CASE" ;;
esac

summary="${#packages[@]} 個套件，Maven $maven、protoc $protoc"
grep -qxF "成功：已安裝 Hadoop 建置工具（$summary）" "$out/run-1.txt" || fail "第一次執行沒有回報成功"
if [[ -e $out/run-2.txt ]]; then
  grep -qxF "略過：Hadoop 建置工具都已安裝（$summary）" "$out/run-2.txt" || fail "重跑時沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "沒有改動，不應回報成功"
fi

# 42 由 shell 計算，輸入的命令回顯時不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  grep -qxF tools-42 "$login" || {
    cat "$login" >&2
    fail "一般使用者登入後不能執行建置工具"
  }
fi

# shellcheck disable=SC2016 # 由 dpkg-query 展開
versions=$(dpkg-query -W -f '${Package} ${Version}\n' "${packages[@]}" openjdk-8-jdk | LC_ALL=C sort)
echo "state: packages=$(sha256sum <<<"$versions")"
echo "state: java=$default"
