#!/usr/bin/env bash
set -euo pipefail

for name in base chain; do
  file=/var/lib/provision-demo/$name.txt
  content="provision demo-$name"

  if [[ ! -f $file ]]; then
    echo "錯誤：沒有 $file" >&2
    exit 1
  fi
  actual=$(<"$file")
  echo "state: $name.txt=$actual"
  if [[ $actual != "$content" ]]; then
    echo "錯誤：$file 的內容不符" >&2
    exit 1
  fi
done
