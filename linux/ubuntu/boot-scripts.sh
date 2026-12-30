#!/usr/bin/env bash
# provision:summary 啟用開機腳本服務
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

script=/etc/rc.local
created=0
changed=0

if [[ -e $script || -L $script ]]; then
  [[ -f $script ]] || provision_die "$script 不是一般檔案"
  if [[ -x $script ]]; then
    provision_skip "$script 已存在，保留原內容"
  else
    chmod +x "$script"
    changed=1
    provision_ok "$script 已存在，保留原內容並加上執行權限"
  fi
else
  provision_write_file "$script" 0755 <<'EOF'
#!/bin/sh
# Runs once at every boot, as root. Add your commands above "exit 0".
exit 0
EOF
  created=1
  changed=1
fi

# /etc 內的服務檔取代 systemd 內建的 static 服務，才能明確設為開機啟動
provision_write_file /etc/systemd/system/rc-local.service 0644 <<'EOF'
[Unit]
Description=/etc/rc.local Compatibility
After=network.target
ConditionFileIsExecutable=/etc/rc.local

[Service]
Type=forking
ExecStart=/etc/rc.local start
TimeoutSec=0
RemainAfterExit=yes
GuessMainPID=no

[Install]
WantedBy=multi-user.target
EOF
[[ $PROVISION_CHANGED == 0 ]] || changed=1

if [[ $(provision_environment) == none ]]; then
  provision_service rc-local.service
else
  [[ $PROVISION_CHANGED == 0 ]] || systemctl daemon-reload
  systemctl is-enabled --quiet rc-local.service || changed=1
  if [[ $created == 1 ]] || systemctl is-active --quiet rc-local.service; then
    provision_service rc-local.service
  else
    # 啟動服務等於立刻執行使用者的開機腳本，所以只設為開機啟動
    systemctl enable rc-local.service
    systemctl is-enabled --quiet rc-local.service || provision_die "rc-local.service 沒有設為開機啟動"
    provision_skip "不立即啟動 rc-local.service，現有的 $script 在下次開機時執行"
  fi
fi

if [[ $changed == 1 ]]; then
  provision_ok "已設定開機腳本服務"
else
  provision_skip "開機腳本服務已是預期的狀態"
fi
