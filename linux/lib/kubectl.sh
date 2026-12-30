# shellcheck shell=bash
# kubectl 的共用函式。在 lib/system.sh 之後載入，不單獨執行。

# 有 kubectl 套件（節點套件）時回傳 0
provision_kubectl_packaged() {
  if [[ -f /etc/alpine-release ]]; then
    # apk info -e 也接受只以 provides 提供這個名稱的套件，所以比對已安裝套件的名稱
    [[ $'\n'$(apk info 2>/dev/null)$'\n' == *$'\n'kubectl$'\n'* ]]
  else
    _provision_is_installed kubectl
  fi
}

# provision_kubectl_completion <kubectl 路徑>：產生 bash 補全並安裝 bash-completion；
# PROVISION_CHANGED 為 1 或 0
provision_kubectl_completion() {
  local content installed=0
  # 先取得完整內容再改動系統，kubectl 失敗時既有的補全檔不變
  content=$("$1" completion bash) || provision_die "無法以 $1 產生 bash 補全"
  [[ -n $content ]] || provision_die "$1 產生的 bash 補全是空的"
  if ! _provision_is_installed bash-completion; then
    provision_install bash-completion || exit 1
    installed=1
  fi
  provision_write_file /usr/local/share/bash-completion/completions/kubectl 644 <<<"$content"
  # shellcheck disable=SC2034 # 由載入的腳本使用
  ((installed == 0)) || PROVISION_CHANGED=1
}
