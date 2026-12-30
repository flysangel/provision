#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
package=openjdk-11-jdk
home=/usr/lib/jvm/java-11-openjdk-amd64

# 這些變數會讓 java 多印出它們的內容
run_java() {
  env -u JAVA_TOOL_OPTIONS -u _JAVA_OPTIONS -u JDK_JAVA_OPTIONS "$@" 2>&1
}

[[ $(dpkg-query -W -f '${db:Status-Status}' "$package" 2>/dev/null) == installed ]] || fail "沒有安裝 $package"
output=$(run_java "$home/bin/java" -version) || fail "無法執行 $home/bin/java"
[[ $output == *'version "11.'* ]] || fail "$home/bin/java 的版本不是 11：$output"
output=$(run_java "$home/bin/javac" -version) || fail "無法執行 $home/bin/javac"
[[ $output == 'javac 11.'* ]] || fail "$home/bin/javac 的版本不是 11：$output"
default=$(readlink -f /usr/bin/java) || fail "沒有 /usr/bin/java"

for file in "$out"/run-*.txt; do
  grep -q "^預設的 java：$default（" "$file" || fail "$file 沒有印出預設的 java：$default"
done

case $PROVISION_TEST_CASE in
default)
  [[ $default == "$home"/* ]] || fail "預設的 java 不是 11：$default"
  ;;
other-version)
  # 由前置腳本保存的是安裝前的預設，也就是另一版的 java
  saved=$(</var/lib/provision-case/java)
  [[ $default == "$saved" ]] || fail "預設的 java 由 $saved 變成 $default"
  output=$(run_java "$saved" -version) || fail "無法執行 $saved"
  [[ $output == *'version "1.8.'* ]] || fail "$saved 的版本不是 8：$output"
  for file in "$out"/run-*.txt; do
    grep -q '，沒有更動' "$file" || fail "$file 沒有說明預設的 java 沒有更動"
  done
  ;;
*) fail "不認得的案例：$PROVISION_TEST_CASE" ;;
esac

grep -q '^成功：已安裝 OpenJDK 11$' "$out/run-1.txt" || fail "第一次執行沒有回報成功"
if [[ -e $out/run-2.txt ]]; then
  grep -q '^略過：OpenJDK 11 已安裝$' "$out/run-2.txt" || fail "重跑時沒有標明略過"
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "沒有改動，不應回報成功"
fi

# 42 由 shell 計算，輸入的命令回顯時不會出現
if [[ $PROVISION_TEST_STAGE == login ]]; then
  login=$out/login-console.txt
  grep -q 'java-42' "$login" || {
    cat "$login" >&2
    fail "一般使用者無法執行 java 與 javac"
  }
fi

version=$(dpkg-query -W -f '${Version}' "$package")
echo "state: package=$version"
echo "state: java=$default"
