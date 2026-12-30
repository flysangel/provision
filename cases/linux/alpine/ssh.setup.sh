#!/usr/bin/env bash
set -euo pipefail

add_user() {
  if [[ -f /etc/alpine-release ]]; then
    adduser -D -s /bin/bash "$1"
  else
    useradd -m -s /bin/bash "$1"
  fi
}

install_ssh() {
  if [[ -f /etc/alpine-release ]]; then
    apk add --no-cache openssh
  else
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends openssh-server openssh-client
  fi
}

# bob 已有金鑰，authorized_keys 沒有以換行結束，並有使用者環境檔
add_bob() {
  add_user bob
  install -d -m 0700 -o bob -g bob /home/bob/.ssh
  ssh-keygen -q -t rsa -N '' -C existing -f /home/bob/.ssh/id_rsa
  printf '# existing' >/home/bob/.ssh/authorized_keys
  echo 'PROVISION_CASE_ENVIRONMENT=enabled' >/home/bob/.ssh/environment
  chown bob:bob /home/bob/.ssh/*
  chmod 0600 /home/bob/.ssh/*
  mkdir -p /var/lib/provision-case
  cp -p /home/bob/.ssh/id_rsa /var/lib/provision-case/bob
}

add_user alice
case $PROVISION_TEST_CASE in
keys)
  install_ssh
  add_bob
  # root 有可用的金鑰，才能確認是設定拒絕它
  install -d -m 0700 /root/.ssh
  ssh-keygen -q -t ed25519 -N '' -f /root/.ssh/provision-case
  cat /root/.ssh/provision-case.pub >>/root/.ssh/authorized_keys
  ;;
image-existing)
  install_ssh
  add_bob
  rm -f /etc/ssh/ssh_host_*
  ssh-keygen -q -t ed25519 -N '' -f /etc/ssh/ssh_host_ed25519_key
  cp -p /etc/ssh/ssh_host_ed25519_key /var/lib/provision-case/host
  sed -i '/^Include/d' /etc/ssh/sshd_config /etc/ssh/ssh_config
  ;;
esac
