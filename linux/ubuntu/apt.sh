#!/usr/bin/env bash
# provision:summary 設定 apt 套件來源並停用自動更新
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

mirror=$(provision_value PROVISION_APT_MIRROR)
timeout=$(provision_value PROVISION_WAIT_TIMEOUT)
# 結尾固定為一個斜線
while [[ $mirror == */ ]]; do
  mirror=${mirror%/}
done
mirror=$mirror/

codename=$(. /etc/os-release && printf '%s' "${VERSION_CODENAME:-}")
[[ $codename =~ ^[a-z]+$ ]] || provision_die "無法從 /etc/os-release 取得 Ubuntu 的版本代號"
suites=("$codename" "$codename-updates" "$codename-security" "$codename-backports")
components=(main restricted universe multiverse)

list=/etc/apt/sources.list
deb822=/etc/apt/sources.list.d/ubuntu.sources
if [[ $codename == jammy ]]; then
  target=$list
  other=$deb822
  content=
  for suite in "${suites[@]}"; do
    content+=${content:+$'\n'}"deb $mirror $suite ${components[*]}"
  done
else
  target=$deb822
  other=$list
  content="Types: deb
URIs: $mirror
Suites: ${suites[*]}
Components: ${components[*]}
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg"
fi

# 檔案存在，且有不是註解也不是空白的行
active() {
  [[ -f $1 ]] && grep -Eqv '^[[:space:]]*(#|$)' "$1"
}

sources_are_expected() {
  [[ -f $target && ! -L $target && $(stat -c %a "$target") == 644 ]] &&
    cmp -s - "$target" <<<"$content" && ! active "$other"
}

# 以 apt 讀到的全部來源確認；其他檔案啟用 proposed 時也會發現。
# indextargets 不列出沒有套件的元件（例如 backports 的 main），所以改用不連網的 --print-uris
check_sources() {
  local uris suite component
  uris=$(apt-get --print-uris update) || provision_die "無法讀回 apt 的套件來源"
  if grep -q "/dists/[^/]*-proposed/" <<<"$uris"; then
    provision_die "apt 啟用了 proposed，請先從 /etc/apt/sources.list.d/ 的其他檔案移除"
  fi
  for suite in "${suites[@]}"; do
    for component in "${components[@]}"; do
      grep -qF "'${mirror}dists/$suite/$component/binary-amd64/Packages" <<<"$uris" ||
        provision_die "apt 沒有使用指定鏡射站的 $suite $component"
    done
  done
}

backup=
written=0
# 沒有完成時還原，包含原本不存在的檔案
cleanup() {
  local status=$? file restored=1
  trap - EXIT
  trap '' HUP INT TERM
  if ((written)); then
    for file in "$list" "$deb822"; do
      rm -f "$file" || restored=0
      if [[ -e $backup/${file##*/} || -L $backup/${file##*/} ]]; then
        cp -a "$backup/${file##*/}" "$file" || restored=0
      fi
    done
    if ((restored)); then
      echo "已還原原本的套件來源" >&2
    else
      echo "錯誤：無法還原套件來源，原本的檔案在 $backup" >&2
      backup=
    fi
  fi
  [[ -z $backup ]] || rm -rf "$backup"
  exit "$status"
}

# 清單的鎖不適用 DPkg::Lock::Timeout，所以短時間重試
update() {
  local deadline=$((SECONDS + (timeout < 30 ? timeout : 30)))
  until provision_apt_get "$timeout" -o APT::Update::Error-Mode=any update; do
    ((SECONDS + 5 < deadline)) || provision_die "無法使用指定的套件來源更新清單"
    sleep 5
  done
}

if sources_are_expected; then
  check_sources
  provision_skip "apt 來源已是指定的內容"
else
  trap cleanup EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  backup=$(mktemp -d)
  for file in "$list" "$deb822"; do
    if [[ -e $file || -L $file ]]; then
      cp -a "$file" "$backup/"
    fi
  done

  written=1
  provision_write_file "$target" 644 <<<"$content"
  if active "$other"; then
    if [[ $other == "$list" ]]; then
      provision_write_file "$other" 644 < <(sed -E '/^[[:space:]]*(#|$)/!s/^/# /' "$backup/${other##*/}")
    else
      rm -f "$other"
    fi
  fi
  update
  sources_are_expected || provision_die "套件來源的檔案與預期不同"
  check_sources
  written=0
  provision_ok "已設定 apt 來源：$codename 的正式版、updates、security 與 backports"
fi

# 與來源分開處理，前面中斷過時重跑仍會補上
provision_write_file /etc/apt/apt.conf.d/20auto-upgrades 644 <<'EOF'
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Unattended-Upgrade "0";
EOF
# 檔名排在後面的設定會覆蓋這裡的值，所以讀回合併後的結果
settings=$(apt-config dump)
for key in APT::Periodic::Update-Package-Lists APT::Periodic::Unattended-Upgrade; do
  grep -qixF "$key \"0\";" <<<"$settings" || provision_die "$key 沒有停用，被其他設定檔覆蓋"
done
if ((PROVISION_CHANGED)); then
  provision_ok "已停用自動更新"
else
  provision_skip "自動更新已停用"
fi
