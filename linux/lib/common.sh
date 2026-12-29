# shellcheck shell=bash
# 腳本共用函式。由腳本在 set -euo pipefail 之後載入，不單獨執行。

# 以同一個版本執行另一支腳本，結束碼原樣回傳
provision_run() {
  sh "$PROVISION_RUN_DIR/run.sh" "$@"
}

# 不是 root 就停止
provision_require_root() {
  [[ "$(id -u)" == 0 ]] || provision_die "需要以 root 執行"
}

provision_ok() {
  printf '成功：%s\n' "$*"
}

# 只印出原因，不結束腳本
provision_skip() {
  printf '略過：%s\n' "$*"
}

provision_die() {
  printf '錯誤：%s\n' "$*" >&2
  exit 1
}

# 不是由入口啟動時，改由同一組腳本內的 run.sh 重新執行。
# 載入時沒有另給參數，所以 "$@" 就是腳本自己的參數；MUST NOT 印出它們。
_provision_root="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
if [[ "${PROVISION_RUN_DIR:-}" != "$_provision_root" ]]; then
  [[ -f "$_provision_root/run.sh" ]] || provision_die "找不到 $_provision_root/run.sh，請重新下載整組腳本"
  _provision_distro="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)"
  exec sh "$_provision_root/run.sh" "${_provision_distro##*/}/${0##*/}" "$@"
fi
unset _provision_root
