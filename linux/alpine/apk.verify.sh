#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

release=$(cut -d. -f1,2 /etc/alpine-release)
mirror=https://dl-cdn.alpinelinux.org/alpine/v$release
expected=$mirror/community$'\n'$mirror/main

shopt -s nullglob
files=(/etc/apk/repositories /etc/apk/repositories.d/*.list)

# 全部檔案中啟用的行只能是穩定版的 main 與 community，因此也不含 edge
actual=$({ grep -Ehv '^[[:space:]]*(#|$)' "${files[@]}" || true; } | sort)
[[ $actual == "$expected" ]] || fail "啟用的套件來源與預期不同：$actual"
[[ $(stat -c %a /etc/apk/repositories) == 644 ]] || fail "/etc/apk/repositories 的權限不是 644"

for file in "${files[@]}"; do
  echo "state: $file=$(sha256sum "$file" | cut -d' ' -f1)"
done
