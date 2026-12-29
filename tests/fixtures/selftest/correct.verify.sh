#!/usr/bin/env bash
set -euo pipefail

value=$(<"$PROVISION_SELFTEST_STATE/value")
echo "state: value=$value"
[[ $value == 1 ]]
