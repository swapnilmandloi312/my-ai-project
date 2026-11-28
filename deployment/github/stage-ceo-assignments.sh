#!/usr/bin/env bash
set -euo pipefail

if [[ "${EVENT_NAME:-}" != schedule || "${OPERATIONS_HOURLY:-}" != true || "${CEO_STAGING:-}" != true ]]; then
  exit 0
fi

# The scoped database function handles the founder policy, budget, and leases.
# The Actions log only reports whether the check ran.
if ! env -u SAL_GITHUB_READ_TOKEN psql -X -qAt -v ON_ERROR_STOP=1 \
  -c 'SET LOCAL statement_timeout = 10000; SELECT sal_ops.stage_ceo_delegations()' >/dev/null 2>&1; then
  echo 'CEO assignment staging failed' >&2
  exit 1
fi
echo 'CEO assignment staging checked'
