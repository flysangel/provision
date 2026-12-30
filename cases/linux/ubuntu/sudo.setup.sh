#!/usr/bin/env bash
set -euo pipefail

# add_admin <名稱> <shell>：建立屬於管理群組、沒有密碼的帳號
add_admin() {
  useradd -m -s "$2" -G sudo "$1"
}

case $PROVISION_TEST_CASE in
admin) add_admin carol /bin/bash ;;
no-admin)
  # 24.04 起的容器映像有屬於 sudo 群組的 ubuntu
  IFS=, read -ra members < <(getent group sudo | cut -d: -f4)
  for user in "${members[@]}"; do
    [[ $user == root ]] || gpasswd -d "$user" sudo
  done
  # 不能登入的成員不算可使用 sudo 的帳號
  add_admin dave /usr/sbin/nologin
  ;;
esac

# 映像的 root 可能已經鎖定；設定公開的測試密碼，才測得到鎖定
chpasswd <<<"root:public-test-value"
mkdir -p /var/lib/provision-case
grep '^root:' /etc/shadow | cut -d: -f2 | sha256sum >/var/lib/provision-case/root
command -v sudo >/var/lib/provision-case/sudo || true
