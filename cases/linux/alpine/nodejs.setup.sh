#!/usr/bin/env bash
set -euo pipefail

case $PROVISION_TEST_CASE in
other-major)
  # 版本條件使 apk 不選目前系統較新的 nodejs；--repository 只在這個指令生效
  apk --wait 600 add --no-cache --repository https://dl-cdn.alpinelinux.org/alpine/v3.22/main 'nodejs~22' npm
  version=$(/usr/bin/node --version)
  [[ $version == v22.* ]] || {
    echo "錯誤：前置安裝的 Node.js 是 $version，不是 22" >&2
    exit 1
  }
  # 由驗證腳本比對輸出寫明原本的版本
  mkdir -p /var/lib/provision-case
  printf '%s\n' "$version" >/var/lib/provision-case/nodejs
  ;;
local-node)
  # nodejs.verify.sh 比對相同的內容
  mkdir -p /usr/local/bin
  printf '%s\n' '#!/bin/sh' 'echo v0.0.1' >/usr/local/bin/node
  chmod 755 /usr/local/bin/node
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
