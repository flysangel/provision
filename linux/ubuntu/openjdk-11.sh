#!/usr/bin/env bash
# provision:summary 安裝 OpenJDK 11，不更動既有的預設 java
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/java.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/java.sh"

package=openjdk-11-jdk
bin=/usr/lib/jvm/java-11-openjdk-amd64/bin

# 讀回這個 JDK 自己的 java 與 javac，不看系統預設的是哪一版
check_jdk() {
  local output
  output=$(env -u JAVA_TOOL_OPTIONS -u _JAVA_OPTIONS -u JDK_JAVA_OPTIONS "$bin/java" -version 2>&1) ||
    provision_die "無法執行 $bin/java"
  [[ $output == *'version "11.'* ]] || provision_die "$bin/java 的版本不是 11"
  output=$(env -u JAVA_TOOL_OPTIONS -u _JAVA_OPTIONS -u JDK_JAVA_OPTIONS "$bin/javac" -version 2>&1) ||
    provision_die "無法執行 $bin/javac"
  [[ $output == 'javac 11.'* ]] || provision_die "$bin/javac 的版本不是 11"
}

provision_require_root
provision_no_args "$@"
before=$(provision_java_default)

if _provision_is_installed "$package"; then
  check_jdk
  provision_skip "OpenJDK 11 已安裝"
else
  provision_java_hold
  provision_install "$package"
  check_jdk
  provision_ok "已安裝 OpenJDK 11"
fi
provision_java_confirm "$before"
