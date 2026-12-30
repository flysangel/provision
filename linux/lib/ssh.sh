# shellcheck shell=bash
# SSH 的設定與金鑰產生程式。在 lib/common.sh 與 lib/system.sh 之後載入，不單獨執行。

# 這次執行是否改動了檔案（1 或 0）；由 ssh.sh 決定回報成功或略過
PROVISION_SSH_CHANGED=0

_provision_ssh_write() {
  provision_write_file "$@"
  # shellcheck disable=SC2034 # 由載入的腳本使用
  ((PROVISION_CHANGED == 0)) || PROVISION_SSH_CHANGED=1
}

# 主設定檔沒有載入 <目錄>/*.conf 時，補在最前面；ssh 與 sshd 都以先出現的值為準
_provision_ssh_include() {
  local file=$1 directory=$2 content=
  [[ ! -f $file ]] || content=$(<"$file")
  if ! grep -Eq "^[[:space:]]*Include[[:space:]]+\"?$directory/\*\.conf" <<<"$content"; then
    _provision_ssh_write "$file" 0644 <<<"Include $directory/*.conf"$'\n'"$content"
  fi
}

provision_ssh_config() {
  _provision_ssh_include /etc/ssh/sshd_config /etc/ssh/sshd_config.d
  _provision_ssh_include /etc/ssh/ssh_config /etc/ssh/ssh_config.d
  # 00- 才會優先於映像附的設定
  _provision_ssh_write /etc/ssh/sshd_config.d/00-provision.conf 0644 <<'EOF'
# 由 provision 的 ssh.sh 產生
PermitRootLogin no
PermitUserEnvironment yes
HostKeyAlgorithms +ssh-rsa
PubkeyAcceptedAlgorithms +ssh-rsa
EOF
  _provision_ssh_write /etc/ssh/ssh_config.d/00-provision.conf 0644 <<'EOF'
# 由 provision 的 ssh.sh 產生
Host *
    StrictHostKeyChecking no
    HostKeyAlgorithms +ssh-rsa
    PubkeyAcceptedAlgorithms +ssh-rsa
EOF
}

# 檢查設定並讀回生效的值；欄位名稱的大小寫依 OpenSSH 的版本而不同。
# 建置映像時沒有主機金鑰，所以一律用暫存目錄內的金鑰
provision_ssh_check() (
  directory=$(mktemp -d)
  created=false
  trap 'rm -rf "$directory"; ! $created || rmdir /run/sshd' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # Ubuntu 的 sshd 需要這個目錄，平常由服務建立
  if [[ ! -f /etc/alpine-release && ! -d /run/sshd ]]; then
    mkdir -m 0755 /run/sshd
    created=true
  fi
  ssh-keygen -q -t ed25519 -N '' -f "$directory/key"
  /usr/sbin/sshd -t -h "$directory/key" || provision_die "sshd 設定的檢查失敗"
  server=$(/usr/sbin/sshd -T -h "$directory/key")
  client=$(ssh -F /etc/ssh/ssh_config -G 127.0.0.1)
  for expected in 'permitrootlogin no' 'permituserenvironment yes' \
    'hostkeyalgorithms (.*,)?ssh-rsa(,.*)?' 'pubkeyacceptedalgorithms (.*,)?ssh-rsa(,.*)?'; do
    grep -Eiqx "$expected" <<<"$server" || provision_die "sshd 的設定沒有生效：${expected%% *}"
  done
  for expected in 'stricthostkeychecking (no|false)' \
    'hostkeyalgorithms (.*,)?ssh-rsa(,.*)?' 'pubkeyacceptedalgorithms (.*,)?ssh-rsa(,.*)?'; do
    grep -Eiqx "$expected" <<<"$client" || provision_die "ssh 的設定沒有生效：${expected%% *}"
  done
)

# 印出主機與使用者金鑰檔的指紋；前後比對就知道 provision-ssh-keys 有沒有改動
provision_ssh_keys_state() {
  local home file
  for file in /etc/ssh/ssh_host_*; do
    [[ ! -f $file ]] || sha256sum "$file"
  done
  while IFS=: read -r _ _ _ _ _ home _; do
    [[ $home == /home/?* ]] || continue
    for file in "$home"/.ssh/{id_rsa,id_rsa.pub,authorized_keys}; do
      [[ ! -f $file ]] || sha256sum "$file"
    done
  done < <(getent passwd)
}

# 安裝 /usr/local/sbin/provision-ssh-keys；映像在容器第一次啟動時自己呼叫，所以不依賴這組腳本
provision_ssh_install_keys_program() {
  _provision_ssh_write /usr/local/sbin/provision-ssh-keys 0755 <<'EOF'
#!/usr/bin/env bash
# 產生缺少的 SSH 主機金鑰，以及 /home 每個使用者的無密碼金鑰與自我授權。
# 不需網路也沒有參數，不覆寫既有金鑰；以 root 執行，任一項失敗時以 1 結束。
set -euo pipefail
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

[[ $(id -u) == 0 ]] || {
  echo "錯誤：需要以 root 執行" >&2
  exit 1
}

status=0
ssh-keygen -A || status=1

# 以使用者自己的身分執行，才不會經由家目錄內的符號連結改到別的檔案
# shellcheck disable=SC2016 # 由使用者的 shell 展開
create='
set -eu
umask 077
cd "$HOME"
mkdir -p .ssh
if [ ! -e .ssh/id_rsa ]; then
  if [ -e .ssh/id_rsa.pub ]; then
    echo "只有公鑰 $HOME/.ssh/id_rsa.pub，沒有私鑰；為了不覆寫它而停止" >&2
    exit 1
  fi
  ssh-keygen -q -t rsa -b 3072 -N "" -C "$(id -un)" -f .ssh/id_rsa
fi
if [ -e .ssh/id_rsa.pub ]; then
  key=$(cat .ssh/id_rsa.pub)
else
  key=$(ssh-keygen -y -P "" -f .ssh/id_rsa)
fi
file=.ssh/authorized_keys
if ! grep -qxF -e "$key" "$file" 2>/dev/null; then
  if [ -s "$file" ] && [ -n "$(tail -c 1 "$file")" ]; then
    echo >>"$file"
  fi
  printf "%s\n" "$key" >>"$file"
fi
'
while IFS=: read -r user _ _ _ _ home _; do
  [[ $home == /home/?* && -d $home ]] || continue
  if ! su -s /bin/sh "$user" -c "$create" </dev/null; then
    echo "錯誤：無法產生 $user 的 SSH 金鑰" >&2
    status=1
  fi
done < <(getent passwd)
exit "$status"
EOF
}
