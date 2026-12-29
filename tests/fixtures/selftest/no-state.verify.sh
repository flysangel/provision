#!/usr/bin/env bash
set -euo pipefail

echo "value=$(<"$PROVISION_SELFTEST_STATE/value")"
