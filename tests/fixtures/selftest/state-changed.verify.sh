#!/usr/bin/env bash
set -euo pipefail

echo "state: value=$(<"$PROVISION_SELFTEST_STATE/value")"
