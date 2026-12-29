#!/usr/bin/env bash
set -euo pipefail

file=/var/lib/provision-demo/base.txt
content='provision demo-base'

if [[ ! -f $file ]]; then
  echo "錯誤：沒有 $file" >&2
  exit 1
fi
actual=$(<"$file")
echo "state: base.txt=$actual"
if [[ $actual != "$content" ]]; then
  echo "錯誤：$file 的內容不符" >&2
  exit 1
fi
