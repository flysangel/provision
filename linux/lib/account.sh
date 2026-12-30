# shellcheck shell=bash
# bigred 帳號的密碼、提醒與 sudoers 規則。在 lib/common.sh 與 lib/system.sh 之後載入，不單獨執行。

# 沒有帶入時使用的公開預設密碼；不是機密
# shellcheck disable=SC2034 # 由載入的腳本使用
PROVISION_DEFAULT_PASSWORD=bigred

# 從環境取出並移除密碼，之後執行的命令就收不到；結果放在下列兩個不匯出的變數
provision_take_password() {
  provision_password=
  provision_password_given=false
  [[ -v PROVISION_BIGRED_PASSWORD ]] || return 0
  provision_password=$PROVISION_BIGRED_PASSWORD
  unset PROVISION_BIGRED_PASSWORD
  # shellcheck disable=SC2034 # 由載入的腳本使用
  provision_password_given=true
  # 空字串多半是呼叫端的範本沒有填到值，靜靜改用公開預設值會造成弱密碼
  [[ -n $provision_password && $provision_password != *$'\n'* ]] ||
    provision_die "PROVISION_BIGRED_PASSWORD 不得為空或含換行"
}

# 比對密碼的程式；bigred.sh 把它安裝成 /usr/local/sbin/provision-password-check
_provision_password_program() {
  cat <<'EOF'
#!/usr/bin/env bash
# 比對 bigred 目前的密碼。沒有參數時與公開預設值比對；--stdin 改為與標準輸入的一行比對。
# 結束碼：0 相同、10 不同、其他為無法判斷。MUST NOT 印出密碼或雜湊。
set -euo pipefail
PATH=/usr/sbin:/usr/bin:/sbin:/bin

password=bigred
if [[ ${1:-} == --stdin ]]; then
  IFS= read -r password
fi

entry=$(getent shadow bigred || grep '^bigred:' /etc/shadow)
hash=${entry#*:}
hash=${hash%%:*}
case $hash in
'') exit 1 ;;
'!'* | '*'*) exit 10 ;; # 不能以密碼登入
esac

if [[ -f /etc/alpine-release ]]; then
  case $hash in
  '$1$'*) type=md5 ;;
  '$5$'*) type=sha256 ;;
  '$6$'*) type=sha512 ;;
  *) exit 1 ;;
  esac
  salt=${hash#'$'?'$'}
  actual=$(printf '%s\n' "$password" | mkpasswd -P 0 -m "$type" -S "${salt%'$'*}")
else
  # shellcheck disable=SC2016 # 內容是 Perl
  actual=$(printf '%s\n%s\n' "$password" "$hash" |
    perl -e 'chomp(my ($p, $h) = <STDIN>); my $c = crypt($p, $h); print defined $c ? $c : ""')
fi
[[ -n $actual && $actual != '*'* ]] || exit 1
[[ $actual == "$hash" ]] || exit 10
EOF
}

_provision_password_compare() {
  bash -c "$(_provision_password_program)" provision-password-check "$@"
}

# 目前的密碼是否等於標準輸入的一行；無法判斷時視為不同
provision_password_matches() {
  _provision_password_compare --stdin 2>/dev/null
}

# 目前的密碼是否等於公開預設值；帳號存在但無法判斷時也視為是，才不會漏掉提醒
provision_password_is_default() {
  local status=0
  getent passwd bigred >/dev/null || return 1
  _provision_password_compare </dev/null 2>/dev/null || status=$?
  ((status != 10))
}

# 需要時印出結尾的提醒
provision_password_reminder() {
  if provision_password_is_default; then
    printf '提醒：bigred 仍使用公開的預設密碼，任何連得到這台主機的人都能登入；請執行 passwd bigred 更改\n'
  fi
}

# provision_sudoers <名稱>：檢查標準輸入的規則後寫入 /etc/sudoers.d/；PROVISION_CHANGED 同 provision_write_file
provision_sudoers() {
  local rules temporary
  rules=$(cat)
  temporary=$(mktemp)
  printf '%s\n' "$rules" >"$temporary"
  if ! visudo -cf "$temporary" >/dev/null; then
    rm -f "$temporary"
    provision_die "sudoers 規則的語法檢查失敗：$1"
  fi
  rm -f "$temporary"
  # 由 cloud-init 產生的 /etc/sudoers 使用舊寫法 #includedir
  if ! grep -Eq '^[@#]includedir[[:space:]]+/etc/sudoers\.d/?[[:space:]]*$' /etc/sudoers; then
    printf '\n@includedir /etc/sudoers.d\n' >>/etc/sudoers
  fi
  provision_write_file "/etc/sudoers.d/$1" 0440 <<<"$rules"
  visudo -c >/dev/null || provision_die "sudoers 的語法檢查失敗"
}

# 安裝登入時的提醒；有改動時 PROVISION_CHANGED 為 1
provision_install_password_reminder() {
  local changed=0
  provision_write_file /usr/local/sbin/provision-password-check 0755 < <(_provision_password_program)
  ((PROVISION_CHANGED == 0)) || changed=1

  # "" 表示不接受參數，bigred 才不能用 --stdin 猜測密碼
  provision_sudoers 90-provision-password-check <<'EOF'
bigred ALL=(root) NOPASSWD: /usr/local/sbin/provision-password-check ""
EOF
  ((PROVISION_CHANGED == 0)) || changed=1

  # Bash 與 BusyBox ash 都會載入；本機 console 沒有中文字型，所以同時寫英文
  provision_write_file /etc/profile.d/provision-password.sh 0644 <<'EOF'
# 由 provision 的 bigred.sh 產生：仍使用公開預設密碼時，每次互動登入都提醒
case $- in
*i*)
  if [ "$(id -un)" = bigred ]; then
    provision_status=0
    sudo -n /usr/local/sbin/provision-password-check >/dev/null 2>&1 || provision_status=$?
    # 10 表示已經改掉；無法判斷時也提醒
    if [ "$provision_status" -ne 10 ]; then
      echo 'WARNING: default password. Run "passwd" to change it now.'
      echo '提醒：仍使用公開的預設密碼，請執行 passwd 更改。'
    fi
    unset provision_status
  fi
  ;;
esac
EOF
  ((PROVISION_CHANGED == 0)) || changed=1
  PROVISION_CHANGED=$changed
}
