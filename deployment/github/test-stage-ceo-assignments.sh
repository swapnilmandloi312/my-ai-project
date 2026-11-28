#!/usr/bin/env bash
set -euo pipefail

repository="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
helper="$repository/deployment/github/stage-ceo-assignments.sh"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
export CEO_TEST_CALLS="$fixture/calls"
export PATH="$fixture:$PATH"

cat >"$fixture/psql" <<'PSQL'
#!/usr/bin/env bash
set -euo pipefail
[[ ! -v SAL_GITHUB_READ_TOKEN ]]
printf '%s\n' "$@" >>"$CEO_TEST_CALLS"
if [[ "${CEO_TEST_FAILURE:-}" == true ]]; then
  echo 'fixture database details' >&2
  exit 1
fi
echo 'fixture database result'
PSQL
chmod +x "$fixture/psql"

EVENT_NAME=schedule OPERATIONS_HOURLY=true CEO_STAGING= bash "$helper"
EVENT_NAME=workflow_dispatch OPERATIONS_HOURLY=true CEO_STAGING=true bash "$helper"
EVENT_NAME=schedule OPERATIONS_HOURLY=false CEO_STAGING=true bash "$helper"
[[ ! -f "$CEO_TEST_CALLS" ]]

output="$(EVENT_NAME=schedule OPERATIONS_HOURLY=true CEO_STAGING=true SAL_GITHUB_READ_TOKEN=fixture bash "$helper")"
[[ "$output" == 'CEO assignment staging checked' ]]
expected=$'-X\n-qAt\n-v\nON_ERROR_STOP=1\n-c\nSET LOCAL statement_timeout = 10000; SELECT sal_ops.stage_ceo_delegations()'
[[ "$(cat "$CEO_TEST_CALLS")" == "$expected" ]]

if output="$(EVENT_NAME=schedule OPERATIONS_HOURLY=true CEO_STAGING=true CEO_TEST_FAILURE=true bash "$helper" 2>&1)"; then
  echo 'Failed database staging did not fail the step' >&2
  exit 1
fi
[[ "$output" == 'CEO assignment staging failed' ]]
echo 'Hourly CEO staging gates passed'
