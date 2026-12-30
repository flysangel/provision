#!/usr/bin/env bash
set -euo pipefail

value=$(<"$PROVISION_SELFTEST_STATE/value")
echo "state: value=$value"
if [[ $value != "${PROVISION_DEMO_VALUE-1}" ]]; then
  echo "錯誤：內容不符" >&2
  exit 1
fi
