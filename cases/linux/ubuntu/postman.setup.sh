#!/usr/bin/env bash
set -euo pipefail

# 首次開機時其他程序可能正在使用套件清單
install_packages() {
  local count=0
  until apt-get update; do
    count=$((count + 1))
    ((count < 60)) || return 1
    sleep 5
  done
  # 有 TERM 但沒有終端機時，26.04 的套件設定會失敗
  env -u TERM DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 \
    apt-get -o DPkg::Lock::Timeout=300 install -y --no-install-recommends "$@"
}

# 假的舊版本
fake_old() {
  mkdir -p /opt/postman/app/resources/app
  printf '{"name": "postman", "version": "0.0.1"}\n' >/opt/postman/app/resources/app/package.json
  echo old >/opt/postman/provision-case-old
}

case $PROVISION_TEST_CASE in
replace) fake_old ;;
unknown-version)
  fake_old
  # 供驗證腳本確認舊的內容不變
  find /opt/postman -type f -exec sha256sum {} + | sort >/var/tmp/provision-case-postman
  # 版本 API 的回應沒有版本；其他呼叫轉給原本的 curl
  install -D -m 0755 /dev/stdin /usr/local/bin/curl <<'EOF'
#!/usr/bin/env bash
api= output= previous=
for argument; do
  [[ $argument != https://dl.pstmn.io/api/version/latest ]] || api=1
  [[ $previous != -o && $previous != --output ]] || output=$argument
  previous=$argument
done
[[ -n $api ]] || exec /usr/bin/curl "$@"
if [[ -n $output ]]; then
  echo '{}' >"$output"
else
  echo '{}'
fi
EOF
  ;;
desktop)
  install_packages xdotool libgtk-3-bin
  # 建立使用者 bigred 與可從遠端登入的桌面
  sh "$PROVISION_TEST_SET/run.sh" ubuntu/xfce.sh
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
