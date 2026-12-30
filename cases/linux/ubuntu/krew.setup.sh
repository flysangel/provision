#!/usr/bin/env bash
set -euo pipefail

saved=/var/lib/provision-case
table=$PROVISION_TEST_SET/lib/tools.sh
mkdir -p "$saved"

# add_user <名稱> <登入的 shell>
add_user() {
  useradd -m -s "$2" "$1"
}

# 寫法與 krew.verify.sh 相同
snapshot() {
  find "$1" -exec stat -c '%n %U %a %Y' {} + | sort
  find "$1" -type f -exec sha256sum {} + | sort
}

# old_krew <使用者>：假的舊版本
old_krew() {
  local home
  home=$(getent passwd "$1" | cut -d: -f6)
  mkdir -p "$home"/.krew/{bin,receipts,store/krew/v0.4.4,index}
  printf '#!/bin/sh\necho "GitTag v0.4.4"\n' >"$home/.krew/store/krew/v0.4.4/krew"
  chmod 755 "$home/.krew/store/krew/v0.4.4/krew"
  echo 'old' >"$home/.krew/receipts/krew.yaml"
  ln -s "$home/.krew/store/krew/v0.4.4/krew" "$home/.krew/bin/kubectl-krew"
  chown -R "$1:" "$home/.krew"
}

case $PROVISION_TEST_CASE in
users)
  add_user alice /bin/bash
  add_user bob /bin/sh
  ;;
existing)
  add_user alice /bin/bash
  add_user bob /bin/bash
  add_user carol /bin/bash
  # alice 已是目標版本，內容由 krew 自己安裝；bob 是舊版本，另有其他外掛
  apt-get update
  env -u TERM DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends curl ca-certificates git
  IFS='|' read -r _ version sum url < <(grep '^krew|' "$table")
  work=$(mktemp -d)
  curl -fsSL --retry 5 -o "$work/krew.tar.gz" "$url"
  tar -xzf "$work/krew.tar.gz" -C "$work"
  cat >"$work/krew.yaml" <<EOF
apiVersion: krew.googlecontainertools.github.com/v1alpha2
kind: Plugin
metadata:
  name: krew
spec:
  version: v$version
  shortDescription: krew
  platforms:
    - selector:
        matchLabels:
          os: linux
          arch: amd64
      uri: $url
      sha256: $sum
      bin: krew
      files:
        - from: ./krew-linux_amd64
          to: krew
EOF
  chmod -R a+rX "$work"
  su -s /bin/sh alice -c "cd / && '$work/krew-linux_amd64' install --manifest='$work/krew.yaml' --archive='$work/krew.tar.gz'"
  rm -rf "$work"
  snapshot /home/alice/.krew/store >"$saved/alice"
  old_krew bob
  mkdir -p /home/bob/.krew/store/ctx/v0.9.5
  echo ctx >/home/bob/.krew/store/ctx/v0.9.5/kubectx
  echo receipt >/home/bob/.krew/receipts/ctx.yaml
  chown -R bob: /home/bob/.krew
  {
    snapshot /home/bob/.krew/store/ctx
    snapshot /home/bob/.krew/receipts/ctx.yaml
  } >"$saved/bob"
  ;;
bad-checksum)
  old_krew root
  snapshot /root/.krew >"$saved/root"
  wrong=$(printf '%064d' 0)
  sed -i -E "s/^(krew\|[^|]*\|)[0-9a-f]{64}\|/\1$wrong|/" "$table"
  grep -q "^krew|[^|]*|$wrong|" "$table"
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
