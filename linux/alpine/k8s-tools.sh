#!/usr/bin/env bash
# provision:summary 一次安裝 kind、kubectl、krew、kustomize、kube-linter、helm 與 hadolint
# provision:environments container system-container vm
# provision:image-build yes
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"
sh "$PROVISION_RUN_DIR/run.sh" --fetch lib/system.sh
. "$PROVISION_RUN_DIR/lib/system.sh"

provision_require_root
provision_no_args "$@"

# 每支腳本自己讀回狀態並印出成功或略過；任一支失敗就停止，之後的不執行
provision_run alpine/kind.sh
provision_run alpine/kubectl.sh
provision_run alpine/krew.sh
provision_run alpine/kustomize.sh
provision_run alpine/kube-linter.sh
provision_run alpine/helm.sh
provision_run alpine/hadolint.sh

# 不寫成功：全部略過時沒有做事
echo "整組 Kubernetes 工具都已就緒"
