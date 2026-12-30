#!/usr/bin/env bash
set -euo pipefail

# 放一支開機腳本；/run 在重開機後清空，標記檔可證明這次開機執行過
if [[ -f /etc/alpine-release ]]; then
  file=/etc/local.d/case.start
else
  file=/etc/rc.local
fi
printf '#!/bin/sh\ntouch /run/provision-case-ran\n' >"$file"
chmod 0755 "$file"
