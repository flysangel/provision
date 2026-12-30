#!/usr/bin/env bash
# provision:summary 設定時區，並以 chrony 向指定的伺服器校時
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

# 印出執行中的 chronyd 的全部來源，每行一個原本指定的名稱；還沒有解析的來源也列出
time_sources() {
  chronyc -N -c 'sources -a' 2>/dev/null | cut -s -d, -f3
}

# 來源只有指定的伺服器；chronyc 把過長的名稱截短並以 > 結尾
time_sources_match() {
  local sources
  sources=$(time_sources) || return 1
  [[ $sources == "$server" || ($sources != *$'\n'* && $sources == *'>' && $server == "${sources%>}"*) ]]
}

provision_require_root
provision_no_args "$@"
timezone=$(provision_value PROVISION_TIMEZONE)
server=$(provision_value PROVISION_NTP_SERVER)

provision_install tzdata chrony
# 安裝後才一定有時區資料，再檢查一次是否存在
timezone=$(provision_value PROVISION_TIMEZONE)
environment=$(provision_environment)
changed=0
restart=0

zone_file=/usr/share/zoneinfo/$timezone
if [[ $(readlink /etc/localtime) != "$zone_file" ]]; then
  ln -sfn "$zone_file" /etc/.localtime.provision
  mv -fT /etc/.localtime.provision /etc/localtime
  changed=1
fi
provision_write_file /etc/timezone 0644 <<<"$timezone"
((PROVISION_CHANGED == 0)) || changed=1

# 整份取代：套件附的設定含有其他伺服器
provision_write_file /etc/chrony/chrony.conf 0644 <<EOF
# 由 provision 的 time.sh 產生
server $server iburst
driftfile /var/lib/chrony/chrony.drift
makestep 1.0 3
rtcsync
EOF
((PROVISION_CHANGED == 0)) || restart=1

if [[ $environment == system-container ]]; then
  # 容器的時鐘由主機決定，chronyd 以 -x 執行而不控制時鐘
  options=$(sed -n 's/^ARGS=//p' /etc/conf.d/chronyd | tail -n 1)
  options=${options#\"}
  options=${options%\"}
  if [[ " $options " != *' -x '* ]]; then
    provision_write_file /etc/conf.d/chronyd 0644 < <(
      grep -v '^ARGS=' /etc/conf.d/chronyd || true
      printf 'ARGS="%s-x"\n' "${options:+$options }"
    )
    restart=1
  fi
fi

if [[ $environment != none ]]; then
  # 同時執行兩個校時服務會互相干擾
  for name in ntpd openntpd; do
    [[ -e /etc/init.d/$name ]] || continue
    if rc-service --quiet "$name" status >/dev/null 2>&1; then
      rc-service "$name" stop
      changed=1
    fi
    if compgen -G "/etc/runlevels/*/$name" >/dev/null; then
      rc-update --all del "$name"
      changed=1
    fi
  done
fi

provision_service chronyd
if [[ $environment != none ]]; then
  if ((restart == 1)) || ! time_sources_match; then
    restart=1
    rc-service chronyd restart
  fi
  for _ in {1..20}; do
    ! time_sources_match || break
    sleep 1
  done
  rc-service --quiet chronyd status >/dev/null 2>&1 || provision_die "chronyd 沒有執行"
  if ! time_sources_match; then
    sources=$(time_sources) || provision_die "無法讀取 chrony 的來源"
    # 名稱還沒有解析時沒有來源，或只有識別碼
    [[ $sources =~ ^(ID#[0-9A-Fa-f]+)?$ ]] || provision_die "chrony 的來源不是只有 $server"
    printf '提示：目前無法解析 %s，chrony 會繼續重試\n' "$server"
  fi
fi

[[ /etc/localtime -ef $zone_file ]] || provision_die "時區沒有設為 $timezone"
if ((changed == 1 || restart == 1)); then
  provision_ok "時區為 $timezone，校時伺服器為 $server"
else
  provision_skip "時區（$timezone）與校時伺服器（$server）沒有變更"
fi
