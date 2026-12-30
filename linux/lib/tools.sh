# shellcheck shell=bash
# 固定版本的 Kubernetes 工具。在 lib/system.sh 之後載入，不單獨執行。

# 唯一定義版本的地方，每個工具一行：<工具>|<版本>|<SHA-256>|<網址>。
# 校驗碼是下載後量測的值；kubectl 的次版本與 lib/kubernetes.sh 的預設相同
_provision_tools='
kind|0.33.0|aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d|https://github.com/kubernetes-sigs/kind/releases/download/v0.33.0/kind-linux-amd64
kubectl|1.37.4|dbb78632a3ce9f64c5dbe98bf4200d3063ef67f806745cdf95caf0e1497f4ca8|https://dl.k8s.io/release/v1.37.4/bin/linux/amd64/kubectl
krew|0.5.0|5d5a221fffdf331d1c5c68d9917530ecd102e0def5b5a6d62eeed1c404efb28a|https://github.com/kubernetes-sigs/krew/releases/download/v0.5.0/krew-linux_amd64.tar.gz
kustomize|5.8.3|cb9e31198d3f63b44848bd0afc4c8efc56e6cfef9c93a4a39a211940e6decd61|https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2Fv5.8.3/kustomize_v5.8.3_linux_amd64.tar.gz
kube-linter|0.8.3|1a6d8419b11971372971fdbc22682b684ebfb7cf1c39591662d1b6ca736c41df|https://github.com/stackrox/kube-linter/releases/download/v0.8.3/kube-linter-linux.tar.gz
helm|4.3.3|6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656|https://get.helm.sh/helm-v4.3.3-linux-amd64.tar.gz
hadolint|2.19.0|be87c92c3ffa61ebaaa241784b133250fdc024f3c15c3b86a02137d967af599c|https://github.com/hadolint/hadolint/releases/download/v2.19.0/hadolint-linux-x86_64
virtctl|1.10.0|a46a344917e7131c5bdebcc186804b16127b9b6606525e39beacfbb9e326e737|https://github.com/kubevirt/kubevirt/releases/download/v1.10.0/virtctl-v1.10.0-linux-amd64
vcluster|0.38.1|11d99017c97bf84afa276c36a6ae7c74a11ee94c93ba2f40993248a24bf50ac3|https://github.com/loft-sh/vcluster/releases/download/v0.38.1/vcluster-linux-amd64
'

# 只有單元測試會改成別的目錄
_provision_tool_directory=/usr/local/bin

# 設定 tool_version、tool_sum 與 tool_url；呼叫的函式把它們宣告為 local
_provision_tool_read() {
  local name
  while IFS='|' read -r name tool_version tool_sum tool_url; do
    [[ $name != "$1" ]] || return 0
  done <<<"$_provision_tools"
  provision_die "不認得的工具：$1"
}

# 印出文字中的第一個版本，不含 v 與 + 之後的部分；沒有時印出「無法判斷」
_provision_tool_parse() {
  local pattern='[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?'
  if [[ $1 =~ $pattern ]]; then
    printf '%s\n' "${BASH_REMATCH[0]}"
  else
    echo 無法判斷
  fi
}

# _provision_tool_probe <工具> <執行檔>：以工具自己的命令印出版本
_provision_tool_probe() {
  local -a arguments
  local output home
  case $1 in
  kubectl | virtctl) arguments=(version --client) ;;
  helm) arguments=(version --short) ;;
  hadolint | vcluster) arguments=(--version) ;;
  *) arguments=(version) ;;
  esac
  # 有的工具查版本時也會寫入家目錄，所以使用暫時的
  home=$(mktemp -d)
  output=$(HOME=$home timeout 30 "$2" "${arguments[@]}" </dev/null 2>/dev/null) || output=
  rm -rf "$home"
  _provision_tool_parse "$output"
}

# provision_tool_version <工具>：印出安裝目錄內目前的版本；沒有安裝時沒有輸出
provision_tool_version() {
  local target=$_provision_tool_directory/$1
  [[ ! -e $target && ! -L $target ]] || _provision_tool_probe "$1" "$target"
}

# _provision_tool_download <工具> <檔案>：下載並比對校驗碼
_provision_tool_download() {
  local tool_version tool_sum tool_url actual
  _provision_tool_read "$1"
  curl -fsSL --retry 3 --connect-timeout 30 -o "$2" "$tool_url" || provision_die "下載 $1 $tool_version 失敗"
  actual=$(sha256sum <"$2")
  [[ ${actual%% *} == "$tool_sum" ]] ||
    provision_die "$1 $tool_version 的校驗碼不符：預期 $tool_sum，實際 ${actual%% *}"
}

# _provision_tool_replace <工具> <版本>：在子 shell 執行，失敗或中斷時也會刪除暫存檔
_provision_tool_replace() (
  tool=$1 expected=$2 target=$_provision_tool_directory/$1
  umask 022
  mkdir -p "${target%/*}"
  [[ ! -d $target ]] || provision_die "$target 是目錄"
  # 暫存檔在同一個目錄，才能以改名一次取代
  work=$(mktemp -d "${target%/*}/.provision.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  _provision_tool_download "$tool" "$work/download"
  case $tool in
  kustomize | kube-linter) member=$tool ;;
  helm) member=linux-amd64/helm ;;
  *) member= ;;
  esac
  if [[ -n $member ]]; then
    tar -xzOf "$work/download" "$member" >"$work/$tool" || provision_die "無法解開 $tool"
  else
    mv "$work/download" "$work/$tool"
  fi
  chmod 755 "$work/$tool"
  version=$(_provision_tool_probe "$tool" "$work/$tool")
  [[ $version == "$expected" ]] || provision_die "下載的 $tool 版本是 $version，不是 $expected"
  mv -f "$work/$tool" "$target"
)

# provision_tool_install <工具>：安裝到 /usr/local/bin 並印出結果；PROVISION_CHANGED 為 1 或 0
provision_tool_install() {
  local tool_version tool_sum tool_url current installed
  _provision_tool_read "$1"
  current=$(provision_tool_version "$1")
  if [[ $current == "$tool_version" ]]; then
    provision_skip "$1 已是 $tool_version"
    PROVISION_CHANGED=0
    return
  fi
  _provision_tool_replace "$1" "$tool_version" || exit 1
  installed=$(provision_tool_version "$1")
  [[ $installed == "$tool_version" ]] ||
    provision_die "安裝後的 $1 版本是 ${installed:-沒有安裝}，不是 $tool_version"
  if [[ -n $current ]]; then
    provision_ok "$1 已由 $current 換成 $tool_version"
  else
    provision_ok "已安裝 $1 $tool_version"
  fi
  PROVISION_CHANGED=1
}

# _provision_krew_as <使用者> <sh 片段> [參數...]：以使用者的身分執行。使用者可能不能登入，所以指定 shell
_provision_krew_as() {
  local user=$1 script=$2
  shift 2
  env -u KREW_ROOT su -s /bin/sh "$user" -c "$script" -- sh "$@" </dev/null
}

# 印出使用者目前的 krew 版本；沒有安裝時沒有輸出
_provision_krew_version() {
  local output
  # shellcheck disable=SC2016 # 由使用者的 shell 展開
  _provision_krew_as "$1" 'program=$HOME/.krew/bin/kubectl-krew; [ -e "$program" ] || [ -L "$program" ]' || return 0
  # shellcheck disable=SC2016
  output=$(_provision_krew_as "$1" 'cd / && timeout 30 "$HOME/.krew/bin/kubectl-krew" version' 2>/dev/null) || output=
  _provision_tool_parse "$output"
}

_provision_krew_replace() (
  user=$1
  _provision_tool_read krew
  umask 022
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  _provision_tool_download krew "$work/krew.tar.gz"
  tar -xzf "$work/krew.tar.gz" -C "$work" ./krew-linux_amd64 || provision_die "無法解開 krew"
  cat >"$work/krew.yaml" <<EOF
apiVersion: krew.googlecontainertools.github.com/v1alpha2
kind: Plugin
metadata:
  name: krew
spec:
  version: v$tool_version
  homepage: https://krew.sigs.k8s.io/
  shortDescription: Package manager for kubectl plugins.
  platforms:
    - selector:
        matchLabels:
          os: linux
          arch: amd64
      uri: $tool_url
      sha256: $tool_sum
      bin: krew
      files:
        - from: ./krew-linux_amd64
          to: krew
        - from: ./LICENSE
          to: .
EOF
  # 使用者要能讀取；內容都是公開的檔案
  chmod 755 "$work" "$work/krew-linux_amd64"
  # 只移開 krew 自己的收據、程式與連結，其他外掛不變；失敗時還原，成功後不留備份
  # shellcheck disable=SC2016
  _provision_krew_as "$user" '
    umask 022
    root=$HOME/.krew
    mkdir -p "$root" && old=$(mktemp -d "$root/.provision.XXXXXX") || exit 1
    move() { if [ -e "$1" ] || [ -L "$1" ]; then mv "$1" "$2"; fi; }
    restore() {
      move "$old/receipt" "$root/receipts/krew.yaml" && move "$old/store" "$root/store/krew" &&
        move "$old/link" "$root/bin/kubectl-krew" && rm -rf "$old"
    }
    if ! { move "$root/receipts/krew.yaml" "$old/receipt" && move "$root/store/krew" "$old/store" &&
      move "$root/bin/kubectl-krew" "$old/link"; }; then
      restore
      exit 1
    fi
    cd /
    if ! "$1/krew-linux_amd64" install --manifest="$1/krew.yaml" --archive="$1/krew.tar.gz"; then
      rm -rf "$root/receipts/krew.yaml" "$root/store/krew" "$root/bin/kubectl-krew"
      restore
      exit 1
    fi
    rm -rf "$old"
  ' "$work" || provision_die "為 $user 安裝 krew 失敗"
)

# provision_krew_install <使用者>：安裝到該使用者的 ~/.krew 並印出結果；PROVISION_CHANGED 為 1 或 0
provision_krew_install() {
  local tool_version tool_sum tool_url current installed
  _provision_tool_read krew
  current=$(_provision_krew_version "$1")
  if [[ $current == "$tool_version" ]]; then
    provision_skip "$1 的 krew 已是 $tool_version"
    PROVISION_CHANGED=0
    return
  fi
  _provision_krew_replace "$1" || exit 1
  installed=$(_provision_krew_version "$1")
  [[ $installed == "$tool_version" ]] ||
    provision_die "安裝後 $1 的 krew 版本是 ${installed:-沒有安裝}，不是 $tool_version"
  if [[ -n $current ]]; then
    provision_ok "$1 的 krew 已由 $current 換成 $tool_version"
  else
    provision_ok "已為 $1 安裝 krew $tool_version"
  fi
  # shellcheck disable=SC2034 # 由載入的腳本使用
  PROVISION_CHANGED=1
}
