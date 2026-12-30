#!/usr/bin/env bash
# provision:summary 安裝 VS Code、繁體中文字型與擴充功能
# provision:environments container system-container vm
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh lib/apt-source.sh lib/user-settings.sh lib/desktop-apps.sh
. "$PROVISION_RUN_DIR/lib/system.sh"
. "$PROVISION_RUN_DIR/lib/apt-source.sh"
. "$PROVISION_RUN_DIR/lib/user-settings.sh"
. "$PROVISION_RUN_DIR/lib/desktop-apps.sh"

# 與規格「確定的清單」相同；增減要先修改規格
extensions=(
  MS-CEINTL.vscode-language-pack-zh-hant
  foxundermoon.shell-format
  DavidAnson.vscode-markdownlint
  shd101wyy.markdown-preview-enhanced
  redhat.vscode-yaml
  exiasr.hadolint
)

changed=0
note_change() {
  [[ $PROVISION_CHANGED == 0 ]] || changed=1
}

# 印出是否允許套件自行加入來源；還沒有設定時沒有輸出
repo_answer() {
  LC_ALL=C debconf-show code | sed -n 's|^[* ]*code/add-microsoft-repo: *||p'
}

# run_code <使用者> <家目錄> <參數>...：以該使用者的身分執行 code 的命令列。
# 清掉執行者的桌面、設定目錄與帶入值，才不會用到別人的設定或傳出密碼
run_code() (
  user=$1 home=$2
  shift 2
  unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS NODE_OPTIONS \
    "${!XDG_@}" "${!VSCODE_@}" "${!PROVISION_@}"
  export HOME=$home USER=$user LOGNAME=$user
  # 不使用 --foreground：code 是 shell 腳本，逾時要連同它的子程序一起結束
  exec runuser -u "$user" -- sh -c 'cd && exec timeout 300 /usr/bin/code "$@"' sh "$@" </dev/null
)

install_extensions() {
  local user=$1 home=$2 id attempt listed version versions=
  for id in "${extensions[@]}"; do
    attempt=1
    until run_code "$user" "$home" --install-extension "$id"; do
      ((attempt < 3)) || provision_die "無法為 $user 安裝擴充功能 $id"
      attempt=$((attempt + 1))
      sleep 5
    done
  done

  listed=$(run_code "$user" "$home" --list-extensions --show-versions) ||
    provision_die "無法列出 $user 的擴充功能"
  for id in "${extensions[@]}"; do
    # 每行是 <識別碼>@<版本>，識別碼的大小寫可能不同
    version=$(awk -F@ -v id="${id,,}" 'tolower($1) == id { print $2; exit }' <<<"$listed")
    [[ -n $version ]] || provision_die "$user 的擴充功能沒有安裝成功：$id"
    versions+="${versions:+、}$id $version"
  done
  provision_ok "已為 $user 安裝擴充功能：$versions"
}

# provision_user_settings 的寫入函式，參數是 <使用者> <家目錄>
write_vscode_settings() {
  local user=$1 home=$2 style=$2/.config/crossnote/style.less
  install_extensions "$user" "$home"

  provision_user_write "$user" "$home/.config/Code/User/settings.json" <<'EOF'
{
  "[markdown]": {
    "editor.defaultFormatter": "DavidAnson.vscode-markdownlint"
  },
  "[yaml]": {
    "editor.defaultFormatter": "redhat.vscode-yaml"
  },
  "editor.fontFamily": "'LXGW WenKai Mono TC', monospace",
  "files.associations": {
    "*.sh": "shellscript",
    "*.vmx": "shellscript"
  },
  "markdown.preview.fontFamily": "'LXGW WenKai Mono TC', monospace",
  "markdownlint.config": {
    "MD014": false,
    "MD029": false
  },
  "redhat.telemetry.enabled": false,
  "terminal.integrated.enableMultiLinePasteWarning": "never",
  "window.newWindowDimensions": "maximized",
  "window.restoreFullscreen": true,
  "window.zoomLevel": 1,
  "workbench.colorTheme": "Default Dark Modern",
  "yaml.schemas": {
    "https://json.schemastore.org/kustomization.json": [
      "kustomization.yaml"
    ],
    "https://raw.githubusercontent.com/argoproj/argo-workflows/master/api/jsonschema/schema.json": [
      "*workflow*.yaml"
    ],
    "https://taskfile.dev/schema.json": [
      "Taskfile.yml",
      "Taskfile.yaml",
      "taskfile.yml",
      "taskfile.yaml"
    ],
    "Kubernetes": [
      "*.yml",
      "*.yaml",
      "!kustomization.yaml",
      "!*workflow*.yaml",
      "!*Taskfile.yml",
      "!*Taskfile.yaml",
      "!*taskfile.yml",
      "!*taskfile.yaml"
    ]
  }
}
EOF
  provision_user_write "$user" "$home/.vscode/argv.json" <<'EOF'
{
  "locale": "zh-tw"
}
EOF

  # 這個檔案不在判斷路徑內，其他編輯器的 Markdown 預覽也會使用它
  if [[ -e $style || -L $style ]]; then
    if [[ ${PROVISION_RESET_SETTINGS:-} != yes ]]; then
      provision_skip "$user 已有 Markdown 預覽的樣式，不更動：$style"
      return 0
    fi
    printf '警告：重設 %s 的 Markdown 預覽樣式，將覆寫：%s\n' "$user" "$style"
  fi
  provision_user_write "$user" "$style" <<'EOF'
.markdown-preview.markdown-preview {
  font-family: "LXGW WenKai Mono TC";
}
EOF
}

provision_require_root
provision_no_args "$@"
provision_user_settings_check
provision_apt_source_check vscode
provision_user_settings_check_running code

# 到這裡為止不改動系統
provision_apt_source_add vscode
note_change

# 套件預設會自行加入沒有比對過指紋的來源
if [[ $(repo_answer) != false ]]; then
  debconf-set-selections <<<'code code/add-microsoft-repo boolean false'
  [[ $(repo_answer) == false ]] || provision_die "無法設定 code 套件不要自行加入來源"
  changed=1
fi

for package in code fontconfig; do
  _provision_is_installed "$package" || changed=1
done
provision_install code fontconfig

provision_desktop_app_install lxgw-wenkai-tc
note_change
provision_user_settings 'VS Code' write_vscode_settings .config/provision/vscode-incomplete .config/Code .vscode
note_change

code_version=$(dpkg-query -W -f '${Version}' code)
if ((changed)); then
  provision_ok "已設定 VS Code $code_version"
else
  provision_skip "VS Code 已是預期的狀態，版本 $code_version"
fi
