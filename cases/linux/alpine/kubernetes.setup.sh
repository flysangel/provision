#!/usr/bin/env bash
set -euo pipefail

# 驗證腳本有相同的函式，用來確認失敗時系統不變
snapshot() {
  apk info -v 2>/dev/null | sort
  sha256sum /etc/apk/world /etc/apk/repositories /etc/fstab
  awk 'NR > 1 { print "swap", $1 }' /proc/swaps
  echo "ip_forward $(</proc/sys/net/ipv4/ip_forward)"
  find /etc/runlevels /etc/init.d /etc/modules-load.d /etc/sysctl.d /etc/crio /etc/crictl.yaml 2>/dev/null | sort
}

# 先裝好入口會補裝的套件，之後的差異才都來自受測腳本
apk --wait 600 add --no-cache curl ca-certificates

case $PROVISION_TEST_CASE in
missing-version | other-minor)
  if [[ $PROVISION_TEST_CASE == other-minor ]]; then
    apk --wait 600 add --no-cache kubeadm~1.37 kubelet~1.37 kubectl~1.37 cri-o~1.37 cri-tools
    # 套件庫只有一個次版本，所以改的是預設值
    library=$PROVISION_TEST_SET/lib/kubernetes.sh
    sed -i 's/^PROVISION_KUBERNETES_DEFAULT=1\.37$/PROVISION_KUBERNETES_DEFAULT=1.36/' "$library"
    grep -qx 'PROVISION_KUBERNETES_DEFAULT=1.36' "$library" || {
      echo "錯誤：沒有改到預設的次版本" >&2
      exit 1
    }
  fi
  # 有啟用中的 swap 且沒有開啟轉送，才能看出串接的腳本沒有執行
  dd if=/dev/zero of=/swapfile bs=1M count=64
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo 0 >/proc/sys/net/ipv4/ip_forward
  # 有些路徑不存在時 find 以非 0 結束
  snapshot >/root/provision-before.txt || true
  [[ -s /root/provision-before.txt ]]
  ;;
standalone-kubectl)
  url=https://dl.k8s.io/release/v1.36.0/bin/linux/amd64/kubectl
  mkdir -p /usr/local/bin
  curl -fsSL --retry 3 -o /usr/local/bin/kubectl "$url"
  checksum=$(curl -fsSL --retry 3 "$url.sha256")
  echo "$checksum  /usr/local/bin/kubectl" | sha256sum -c
  chmod 755 /usr/local/bin/kubectl
  /usr/local/bin/kubectl version --client
  ;;
*)
  echo "錯誤：不認得的案例：$PROVISION_TEST_CASE" >&2
  exit 1
  ;;
esac
