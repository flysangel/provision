#!/usr/bin/env bash
# provision:summary 設定語系與鍵盤
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

# 精簡的容器映像以 /etc/dpkg/dpkg.cfg.d/excludes 排除翻譯訊息，這裡不更動
provision_install locales language-pack-zh-hant keyboard-configuration

changed=0
note_change() {
  [[ $PROVISION_CHANGED == 0 ]] || changed=1
}

locales=(en_US.UTF-8 zh_TW.UTF-8)
generate=0

# 寫進產生清單，之後語系套件更新重新產生時才會保留
if [[ -f /etc/locale.gen ]]; then
  content=$(sed -E 's/^#[[:space:]]*((en_US|zh_TW)\.UTF-8 UTF-8)[[:space:]]*$/\1/' /etc/locale.gen)
  for name in "${locales[@]}"; do
    grep -qxF "$name UTF-8" <<<"$content" || content+=$'\n'"$name UTF-8"
  done
  provision_write_file /etc/locale.gen 0644 <<<"$content"
  [[ $PROVISION_CHANGED == 0 ]] || generate=1
  note_change
fi

# locale -a 的寫法是 en_US.utf8；先存起來，grep -q 提早結束才不會讓管線失敗
available=$(locale -a)
for name in "${locales[@]}"; do
  grep -qxF "${name%.UTF-8}.utf8" <<<"$available" || generate=1
  # 22.04 的 locale-gen 讀 supported.d，不讀 /etc/locale.gen
  if [[ -d /var/lib/locales/supported.d ]]; then
    grep -rqxF "$name UTF-8" /var/lib/locales/supported.d || generate=1
  fi
done
if ((generate)); then
  locale-gen "${locales[@]}" || provision_die "產生語系失敗"
  changed=1
fi

# 24.04 起 /etc/default/locale 可能是指向 /etc/locale.conf 的連結，寫到目標才不會取代連結
target=$(readlink -f /etc/default/locale)
provision_write_file "$target" 0644 <<<'LANG=en_US.UTF-8'
note_change

# 下次開機生效
provision_write_file /etc/default/keyboard 0644 <<'EOF'
XKBMODEL="pc105"
XKBLAYOUT="us"
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE="guess"
EOF
note_change

# SSH 用戶端會送來自己的 LANG 與 LC_*，所以 LC_ALL 也要設定
provision_write_file /etc/profile.d/provision-locale.sh 0644 <<'EOF'
# 由 provision 的 locale.sh 產生：SSH 登入用中文，console 沒有中文字型所以用英文
if [ -n "${SSH_CONNECTION:-}" ]; then
  LANG=zh_TW.UTF-8
else
  LANG=en_US.UTF-8
fi
LC_ALL=$LANG
export LANG LC_ALL
unset LANGUAGE
EOF
note_change

available=$(locale -a)
for name in "${locales[@]}"; do
  grep -qxF "${name%.UTF-8}.utf8" <<<"$available" || provision_die "沒有產生語系 $name"
  # 語系不能使用時，警告會和結果混在一起
  [[ $(env LC_ALL="$name" locale charmap 2>&1) == UTF-8 ]] || provision_die "語系 $name 不能使用"
done

if ((changed)); then
  provision_ok "已設定語系與鍵盤"
else
  provision_skip "語系與鍵盤已是指定的設定，沒有改動"
fi
