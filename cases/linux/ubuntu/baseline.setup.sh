#!/usr/bin/env bash
set -euo pipefail

# 只有 fails-midway 使用：既有的 sshd 設定無效，讓 ssh.sh 失敗
mkdir -p /etc/ssh
echo 'NotAnSshdOption yes' >/etc/ssh/sshd_config
