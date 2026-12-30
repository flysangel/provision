#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

digest() {
  sha256sum "$1" | cut -d' ' -f1
}

case=$PROVISION_TEST_CASE

if [[ $PROVISION_TEST_STAGE == image ]]; then
  for type in rsa ecdsa ed25519; do
    echo "differs: host-$type=$(digest "/etc/ssh/ssh_host_${type}_key")"
  done
  echo "differs: alice=$(digest /home/alice/.ssh/id_rsa)"
  grep -qxF "$(</home/alice/.ssh/id_rsa.pub)" /home/alice/.ssh/authorized_keys || fail "alice 沒有自我授權"
  exit
fi

# 第一次有改動；第二次沒有改動，所以標明略過而不回報成功
grep -q '^成功：' "$PROVISION_TEST_OUTPUT/run-1.txt" || fail "第一次執行沒有回報成功"
second=$PROVISION_TEST_OUTPUT/run-2.txt
if [[ -e $second ]]; then
  grep -q '^略過：SSH 已是預期的狀態' "$second" || fail "第二次執行沒有標明略過"
  ! grep -q '^成功：' "$second" || fail "第二次執行沒有改動，卻回報成功"
fi

for file in /etc/ssh/sshd_config /etc/ssh/ssh_config; do
  [[ $(grep -c "^Include $file.d/\*.conf" "$file") == 1 ]] || fail "$file 沒有載入 $file.d"
done
echo "state: config=$(cat /etc/ssh/*_config /etc/ssh/*_config.d/00-provision.conf | sha256sum)"
echo "state: program=$(digest /usr/local/sbin/provision-ssh-keys)"
echo "state: shadow=$(sha256sum </etc/shadow)"

mapfile -t keys < <(find / -xdev -type f \( -name 'ssh_host_*_key' -o -name 'id_*' \) ! -name '*.pub' -path '*ssh*' | sort)

if [[ $PROVISION_TEST_ENVIRONMENT == container ]]; then
  expected=
  if [[ $case == image-existing ]]; then
    expected='/etc/ssh/ssh_host_ed25519_key /home/bob/.ssh/id_rsa'
    cmp /etc/ssh/ssh_host_ed25519_key /var/lib/provision-case/host || fail "主機金鑰被覆寫"
    cmp /home/bob/.ssh/id_rsa /var/lib/provision-case/bob || fail "bob 的金鑰被覆寫"
  fi
  [[ ${keys[*]} == "$expected" ]] || fail "映像內的私鑰與預期不同：${keys[*]}"
  for file in "$PROVISION_TEST_OUTPUT"/run-*.txt; do
    grep -q '^略過：.*不產生 SSH 金鑰' "$file" || fail "$file 沒有標明略過產生金鑰"
    grep -q '^略過：.*不啟動 sshd' "$file" || fail "$file 沒有標明略過啟動"
  done
  ! pgrep -x sshd >/dev/null 2>&1 || fail "sshd 不應執行"
  echo "state: keys=${keys[*]}"
  exit
fi

for file in "${keys[@]}"; do
  echo "state: $file=$(digest "$file")"
done
for type in rsa ecdsa ed25519; do
  [[ -s /etc/ssh/ssh_host_${type}_key ]] || fail "沒有 $type 主機金鑰"
done
cmp /home/bob/.ssh/id_rsa /var/lib/provision-case/bob || fail "bob 的金鑰被覆寫"
[[ $(head -n 1 /home/bob/.ssh/authorized_keys) == '# existing' ]] || fail "bob 的 authorized_keys 被改壞"
for user in alice bob; do
  echo "state: authorized-$user=$(grep -c . "/home/$user/.ssh/authorized_keys")"
  [[ $(stat -c '%U %a' "/home/$user/.ssh/id_rsa") == "$user 600" ]] || fail "$user 的私鑰權限不符"
done

# 不指定 StrictHostKeyChecking：由用戶端設定決定，BatchMode 下仍要詢問時會失敗
connect() {
  local user=$1
  shift
  su - "$user" -c "ssh -n -o BatchMode=yes -o ConnectTimeout=10 -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR $*"
}
# 前一次驗證以 root 登入失敗，sshd 可能暫時拒絕這個來源
for _ in {1..30}; do
  ! connect alice alice@127.0.0.1 true 2>/dev/null || break
  sleep 1
done
for user in alice bob; do
  # .bashrc 或登入訊息不影響最後一行
  [[ $(connect "$user" "$user@127.0.0.1" id -un | tail -n 1) == "$user" ]] || fail "$user 不能以金鑰登入自己"
  [[ $(connect "$user" -o HostKeyAlgorithms=ssh-rsa -o PubkeyAcceptedAlgorithms=ssh-rsa "$user@127.0.0.1" id -un | tail -n 1) == "$user" ]] ||
    fail "$user 不能以 ssh-rsa 登入"
done
connect bob bob@127.0.0.1 env | grep -qx PROVISION_CASE_ENVIRONMENT=enabled || fail "使用者環境檔沒有生效"
if ssh -n -i /root/.ssh/provision-case -o BatchMode=yes -o UserKnownHostsFile=/dev/null root@127.0.0.1 true 2>/dev/null; then
  fail "root 可以登入"
fi
