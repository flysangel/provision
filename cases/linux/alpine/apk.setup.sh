#!/usr/bin/env bash
set -euo pipefail

# 原本啟用 edge，且另有 apk 會讀取的清單
echo 'https://dl-cdn.alpinelinux.org/alpine/edge/testing' >>/etc/apk/repositories
mkdir -p /etc/apk/repositories.d
echo 'https://dl-cdn.alpinelinux.org/alpine/edge/community' >/etc/apk/repositories.d/case.list
