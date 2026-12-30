#!/usr/bin/env bash
set -euo pipefail

alpine=false
[[ ! -f /etc/alpine-release ]] || alpine=true

add_user() {
  if $alpine; then
    adduser -D -s /bin/bash -u "$2" "$1"
  else
    useradd -m -s /bin/bash -u "$2" "$1"
  fi
}

case $PROVISION_TEST_CASE in
default-ssh)
  if $alpine; then
    apk add --no-cache openssh
    rc-update add sshd default
    rc-service sshd restart
  else
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y openssh-server
    systemctl enable --now ssh
  fi
  ;;
changed-password)
  # 先以預設密碼建立，再由使用者改掉
  if $alpine; then
    sh "$PROVISION_TEST_SET/run.sh" alpine/bigred.sh
  else
    sh "$PROVISION_TEST_SET/run.sh" ubuntu/bigred.sh
  fi
  chpasswd <<<"bigred:$PROVISION_CASE_PASSWORD"
  ;;
existing-update)
  add_user bigred 1001
  chpasswd <<<"bigred:old-public-test-value"
  ;;
uid-taken) add_user other 1001 ;;
uid-differs)
  add_user bigred 1500
  chpasswd <<<"bigred:$PROVISION_CASE_PASSWORD"
  ;;
esac
