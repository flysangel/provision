#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "錯誤：$*" >&2
  exit 1
}

out=$PROVISION_TEST_OUTPUT
table=$PROVISION_TEST_SET/lib/tools.sh

# 印出 lib/tools.sh 內固定的版本
expected_version() {
  local version
  version=$(sed -n "s/^$1|\([^|]*\)|.*/\1/p" "$table")
  [[ -n $version ]] || fail "讀不到 $1 期望的版本"
  printf '%s\n' "$version"
}

# expect_version <工具> <命令...>：可執行，且版本是固定的值
expect_version() {
  local tool=$1 expected output
  shift
  expected=$(expected_version "$tool")
  output=$("$@" 2>/dev/null) || fail "無法執行 $tool"
  [[ $output =~ [0-9]+\.[0-9]+\.[0-9]+ ]] || fail "讀不出 $tool 的版本：$output"
  [[ ${BASH_REMATCH[0]} == "$expected" ]] || fail "$tool 是 ${BASH_REMATCH[0]}，應為 $expected"
  echo "state: $tool=$expected"
}

# 每次執行的輸出都有符合的行
expect_line() {
  local file
  for file in "$out"/run-*.txt; do
    grep -q "$1" "$file" || fail "$file 沒有符合的輸出：$1"
  done
}

if [[ $PROVISION_TEST_CASE == bad-checksum ]]; then
  # helm 之前的照裝，之後的沒有執行
  expect_line '^錯誤：helm .*校驗碼不符'
  ! grep -E 'hadolint|已就緒' "$out"/run-*.txt >&2 || fail "helm 失敗後仍繼續執行"
  for tool in helm hadolint; do
    [[ ! -e /usr/local/bin/$tool ]] || fail "不應安裝 $tool"
  done
  expect_version kube-linter kube-linter version
  exit
fi

expect_version kind kind version
expect_version kustomize kustomize version
expect_version kube-linter kube-linter version
expect_version helm helm version --short
expect_version hadolint hadolint --version
expect_version krew "$(getent passwd root | cut -d: -f6)/.krew/bin/kubectl-krew" version

if [[ $PROVISION_TEST_CASE == node ]]; then
  # 節點的 kubectl 不變；寫法與 k8s-tools.setup.sh 相同
  kubectl=$(/usr/bin/kubectl version --client) || fail "無法執行 /usr/bin/kubectl"
  cmp /var/lib/provision-case/kubectl <(printf '%s\n' "$kubectl") >&2 || fail "節點的 kubectl 被更動"
  [[ ! -e /usr/local/bin/kubectl ]] || fail "已是節點，不應有 /usr/local/bin/kubectl"
  version=$(sed -n 's/^Client Version: *//p' <<<"$kubectl")
  expect_line "^略過：已有節點套件的 kubectl（${version//./\\.}）"
  echo "state: kubectl=$version"
else
  expect_version kubectl /usr/local/bin/kubectl version --client
  completion=/usr/local/share/bash-completion/completions/kubectl
  grep -q __start_kubectl "$completion" || fail "沒有 kubectl 的補全"
  echo "state: completion=$(sha256sum <"$completion")"
fi

expect_line '^略過：.*不建立 kind 容器網路'
expect_line '^整組 Kubernetes 工具都已就緒$'
grep -q '^成功：已安裝 hadolint' "$out/run-1.txt" || fail "第一次執行沒有回報成功"
if [[ -e $out/run-2.txt ]]; then
  ! grep '^成功：' "$out/run-2.txt" >&2 || fail "重跑時沒有改動，卻回報成功"
fi
