# shellcheck shell=bash
# Kubernetes 節點的共用函式。在 lib/system.sh 之後載入，不單獨執行。

# 這一版 provision 驗證過的次版本；兩個發行版共用
PROVISION_KUBERNETES_DEFAULT=1.37

_provision_kubernetes_packages=(kubeadm kubelet kubectl cri-o cri-tools)

# 印出目標次版本；空字串視為沒有指定，不合規則時停止。以 target=$(provision_kubernetes_version) 使用
provision_kubernetes_version() {
  local value=${PROVISION_KUBERNETES_VERSION:-$PROVISION_KUBERNETES_DEFAULT}
  [[ $value =~ ^1\.(0|[1-9][0-9]*)$ ]] ||
    provision_die "PROVISION_KUBERNETES_VERSION 必須是次版本，例如 $PROVISION_KUBERNETES_DEFAULT"
  printf '%s\n' "$value"
}

# 每行印出一個已安裝的節點套件：<套件> <版本>
_provision_kubernetes_installed() {
  local package line
  if [[ -f /etc/alpine-release ]]; then
    for package in "${_provision_kubernetes_packages[@]}"; do
      while IFS= read -r line; do
        [[ $line != "$package"-[0-9]* ]] || printf '%s %s\n' "$package" "${line#"$package"-}"
      done < <(apk info -v 2>/dev/null)
    done
  else
    # 有任何一個套件沒有安裝時，dpkg-query 以非 0 結束，但仍會印出其他套件
    { dpkg-query -W -f '${db:Status-Status} ${Package} ${Version}\n' \
      "${_provision_kubernetes_packages[@]}" 2>/dev/null || true; } |
      awk '$1 == "installed" { print $2, $3 }'
  fi
}

# provision_kubernetes_action <目標次版本>：印出要做的動作，或在不能更換時停止。
#   install   沒有節點套件，全部安裝
#   complete  都是目標次版本，只補上缺少的套件
#   skip      全部是目標次版本
#   replace   呼叫端明確指定了別的次版本，全部更換
# cri-tools 的次版本不列入比對：Alpine 提供的與 Kubernetes 不同，仍可搭配使用
provision_kubernetes_action() {
  local target=$1 installed package version count=0 compared=0 current='' other=false
  installed=$(_provision_kubernetes_installed)
  while read -r package version; do
    [[ -n $package ]] || continue
    count=$((count + 1))
    [[ $package != cri-tools ]] || continue
    compared=$((compared + 1))
    current+="${current:+、}$package $version"
    [[ $version == "$target".* ]] || other=true
  done <<<"$installed"

  if ((compared == 0)); then
    echo install
  elif $other; then
    [[ -n ${PROVISION_KUBERNETES_VERSION:-} ]] || provision_die "節點已安裝別的次版本（$current），這一版 provision 的預設是" \
      "$target，不會自動更換；要更換時以 PROVISION_KUBERNETES_VERSION 明確指定次版本，例如 PROVISION_KUBERNETES_VERSION=$target"
    echo replace
  elif ((count < ${#_provision_kubernetes_packages[@]})); then
    echo complete
  else
    echo skip
  fi
}

# provision_kubernetes_check_key <Kubernetes|CRI-O> <金鑰檔>：檔案必須剛好含一把主金鑰，且指紋是固定的值
provision_kubernetes_check_key() {
  local name=$1 file=$2 expected home listed actual
  case $name in
  Kubernetes) expected=DE15B14486CD377B9E876E1A234654DA9A296436 ;;
  CRI-O) expected=85B67D5C50100B1AC8CEFE49CBA9C85640A2B579 ;;
  *) provision_die "不認得的套件來源：$name" ;;
  esac
  # 使用暫時的家目錄，不在 root 的家目錄留下檔案
  home=$(mktemp -d)
  listed=$(gpg --homedir "$home" --batch --show-keys --with-colons "$file" 2>/dev/null) || listed=
  rm -rf "$home"
  # 主金鑰的指紋是 pub 之後的第一個 fpr；子金鑰的 fpr 不列入
  actual=$(awk -F: '
    $1 == "pub" || $1 == "sec" { primary = 1; next }
    $1 == "fpr" && primary { printf "%s%s", separator, $10; separator = " "; primary = 0 }
  ' <<<"$listed")
  [[ $actual == "$expected" ]] ||
    provision_die "$name 套件來源的簽章金鑰不符：預期 $expected，實際 ${actual:-讀不出指紋}"
}

# 寫入 CRI-O 與 crictl 的設定；PROVISION_CHANGED 為 1 或 0
provision_kubernetes_config() {
  local cgroup_manager=systemd changed
  [[ ! -f /etc/alpine-release ]] || cgroup_manager=cgroupfs
  # default_capabilities 是 CRI-O 的預設再加上最後四項，容器內的 SSH、sudo 與 ping 需要它們。
  # 叢集網路元件的外掛放在 /opt/cni/bin，Alpine 的套件放在 /usr/libexec/cni
  provision_write_file /etc/crio/crio.conf.d/20-provision.conf 644 <<EOF
[crio.runtime]
cgroup_manager = "$cgroup_manager"
conmon_cgroup = "pod"
default_runtime = "crun"
default_capabilities = [
  "CHOWN",
  "DAC_OVERRIDE",
  "FSETID",
  "FOWNER",
  "SETGID",
  "SETUID",
  "SETPCAP",
  "NET_BIND_SERVICE",
  "KILL",
  "SETFCAP",
  "AUDIT_WRITE",
  "SYS_CHROOT",
  "NET_RAW",
]

[crio.network]
plugin_dirs = ["/opt/cni/bin/", "/usr/libexec/cni/"]
EOF
  changed=$PROVISION_CHANGED
  provision_write_file /etc/crictl.yaml 644 <<'EOF'
runtime-endpoint: unix:///run/crio/crio.sock
image-endpoint: unix:///run/crio/crio.sock
EOF
  # shellcheck disable=SC2034 # 由載入的腳本使用
  [[ $changed == 0 ]] || PROVISION_CHANGED=1
}
