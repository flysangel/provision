#!/usr/bin/env bash
# provision:summary 等待 cloud-init 與套件管理結束後移除 cloud-init
# provision:environments system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

# 主機目前的網路、帳號權限與登入方式，不是 cloud-init 自己的設定
kept=(
  /etc/netplan/50-cloud-init.yaml
  /etc/sudoers.d/90-cloud-init-users
  /etc/ssh/sshd_config.d/50-cloud-init.conf
)

# 印出還在的套件，包含已移除但留下設定檔的
remaining_packages() {
  local package status
  for package in cloud-init cloud-init-base; do
    status=$(dpkg-query -W -f '${db:Status-Status}' "$package" 2>/dev/null) || status=
    [[ -z $status || $status == not-installed ]] || printf '%s\n' "$package"
  done
}

# 這次開機不會執行 cloud-init，例如剛安裝而還沒重開機；這時 status --wait 會一直等它開始
will_not_run() {
  local jobs
  [[ ! -e /run/cloud-init/status.json ]] || return 1
  jobs=$(systemctl list-jobs --no-legend --plain --full) || return 1
  [[ $jobs != *cloud-* ]]
}

wait_for_cloud_init() {
  local code=0 output
  if ! command -v cloud-init >/dev/null; then
    # 只剩設定檔時沒有命令，也沒有東西要等
    [[ $(dpkg-query -W -f '${db:Status-Status}\n' "${packages[@]}") != *installed* ]] ||
      provision_die "已安裝 cloud-init 卻沒有 cloud-init 命令，無法確認它是否結束；沒有移除"
    return
  fi
  if will_not_run; then
    provision_skip "cloud-init 這次開機沒有執行，不需等待"
    return
  fi
  output=$(timeout "$total" cloud-init status --wait 2>/dev/null) || code=$?
  [[ $code != 124 ]] || provision_die "cloud-init 在 $total 秒內沒有結束；沒有移除"
  # 1 與 2 表示已結束但有錯誤或警告；沒有印出狀態則是命令本身失敗
  [[ $code =~ ^[012]$ && $output == *"status: "* ]] ||
    provision_die "無法取得 cloud-init 的狀態（結束碼 $code）；沒有移除"
}

time_left() {
  local left=$((deadline - SECONDS))
  echo "$((left > 0 ? left : 1))"
}

# 移除套件時若刪除或改動了要保留的檔案，就放回原本的內容
restore_kept() {
  local file
  for file in "${kept[@]}"; do
    [[ -e $backup$file ]] || continue
    if ! cmp -s "$backup$file" "$file"; then
      mkdir -p "${file%/*}"
      cp -a "$backup$file" "$file"
    fi
  done
}

provision_require_root
provision_no_args "$@"
total=$(provision_value PROVISION_WAIT_TIMEOUT)
if [[ $(provision_environment) == none ]]; then
  provision_skip "沒有服務管理程式，不移除 cloud-init"
  exit
fi
provision_refuse_in_cloud_init

mapfile -t packages < <(remaining_packages)
if ((${#packages[@]} == 0)) && [[ ! -e /etc/cloud && ! -e /var/lib/cloud ]]; then
  provision_skip "沒有安裝 cloud-init"
  exit
fi

if ((${#packages[@]} > 0)); then
  SECONDS=0
  deadline=$total
  wait_for_cloud_init
  echo "等待 cloud-init：$SECONDS 秒"

  # 模擬不需要鎖；其他程式正在安裝套件時可能失敗，所以在時限內重試
  until plan=$(provision_apt_get 1 -s purge "${packages[@]}" 2>/dev/null); do
    ((SECONDS + 5 < deadline)) || provision_die "無法模擬移除 cloud-init；沒有移除"
    sleep 5
  done
  while read -r action name _; do
    case "$action ${name%%:*}" in
    "Remv netplan.io" | "Purg netplan.io" | "Remv openssh-server" | "Purg openssh-server" | "Remv sudo" | "Purg sudo" | "Remv sudo-rs" | "Purg sudo-rs")
      provision_die "移除 cloud-init 會連帶移除 $name；沒有移除"
      ;;
    esac
  done <<<"$plan"

  backup=$(mktemp -d)
  trap 'rm -rf "$backup"' EXIT
  for file in "${kept[@]}"; do
    [[ ! -e $file ]] || cp -a --parents "$file" "$backup"
  done

  started=$SECONDS
  removed=true
  provision_apt_get "$(time_left)" purge "${packages[@]}" || removed=false
  restore_kept
  $removed || provision_die "移除 cloud-init 失敗：套件管理在時限內沒有結束，或移除時發生錯誤"
  echo "等待套件管理並移除：$((SECONDS - started)) 秒"
fi

rm -rf /etc/cloud /var/lib/cloud
systemctl daemon-reload

left=$(remaining_packages)
[[ -z $left ]] || provision_die "套件仍在：${left//$'\n'/ }"
[[ ! -e /etc/cloud && ! -e /var/lib/cloud ]] || provision_die "/etc/cloud 或 /var/lib/cloud 仍在"
provision_ok "已移除 cloud-init，並保留目前的網路、sudo 與 SSH 設定"
