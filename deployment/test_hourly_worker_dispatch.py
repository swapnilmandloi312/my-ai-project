"""Exercise the actual hosted shell routing without real secrets or network."""

import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest
from unittest.mock import patch

from swapnil_ai_labs import evidence_worker


WORKFLOW = Path(__file__).resolve().parents[1] / ".github/workflows/hourly-scoped-worker.yml"


class HourlyWorkerDispatchTest(unittest.TestCase):
    def test_external_canaries_are_one_scoped_job_even_if_batch_four_is_requested(self):
        for mode, adapter in (("market-canary", "world-bank"), ("npm-canary", "npm"),
                              ("data-engineering-canary", "world-bank-quality"),
                              ("model-evaluation-canary", "model-eval")):
            with self.subTest(mode=mode):
                self.assert_one_job(mode, adapter)

    def test_adapter_failure_does_not_block_the_next_job(self):
        with patch("sys.argv", ["evidence_worker", "--operations", "--batch", "4"]), patch.object(
            evidence_worker, "run_one", side_effect=["adapter failed", "stored", "idle"]
        ) as run:
            with self.assertRaisesRegex(SystemExit, "evidence adapter failed"):
                evidence_worker.main()
        self.assertEqual(run.call_count, 3)

    def test_only_scheduled_operations_claims_carry_hosted_provenance(self):
        for event in ("schedule", "workflow_dispatch"):
            with self.subTest(event=event), patch.dict(os.environ, {
                "GITHUB_RUN_ID": "123", "GITHUB_RUN_ATTEMPT": "2", "GITHUB_EVENT_NAME": event,
            }), patch.object(evidence_worker, "sql", return_value="null") as sql:
                self.assertEqual(evidence_worker.run_one(operations=True), "idle")
                if event == "schedule":
                    sql.assert_called_once_with(
                        "SELECT coalesce(sal_ops.claim_hosted_operations_evidence(:'run')::text,'null');",
                        run="123:2",
                    )
                else:
                    sql.assert_called_once_with("SELECT coalesce(sal_ops.claim_operations_evidence_job()::text,'null');")

    def test_scheduled_operations_get_first_slot_and_failures_stay_visible(self):
        yaml = WORKFLOW.read_text()
        script = textwrap.dedent(re.split(r"(?m)^\s{8}run: \|\s*\n", yaml, maxsplit=1)[1])
        start = script.index('  batch=4\n')
        end = script.index('\nelse\n', start)
        schedule = """set -eu
env() { shift 2; "$@"; }
python3() {
    printf '%s\n' "$3 $4 $5"
    if [[ "$3" == --operations ]]; then return 1; fi
}
bash() { echo staging; }
psql() { return "$MATERIALIZE_STATUS"; }
OPERATIONS_HOURLY=true
EVIDENCE_HOURLY=true
EVIDENCE_SCHEDULES=true
""" + script[start:end]
        for materialize_status, expected in (
            ("0", ["--operations --batch 2", "staging", "--public-github --batch 2"]),
            ("1", ["--operations --batch 2", "staging"]),
        ):
            with self.subTest(materialize_status=materialize_status):
                run = subprocess.run(
                    ["bash", "-c", schedule],
                    env={**os.environ, "MATERIALIZE_STATUS": materialize_status},
                    capture_output=True, text=True, timeout=10,
                )
                self.assertEqual(run.returncode, 1, run.stderr)
                self.assertEqual(run.stdout.splitlines(), expected)

    def assert_one_job(self, mode, adapter):
        yaml = WORKFLOW.read_text()
        self.assertRegex(yaml, rf"(?m)^\s+- {mode}\s*$")
        self.assertIn(f"inputs.mode == '{mode}'", yaml)
        self.assertIn("github.ref == 'refs/heads/main'", yaml)
        self.assertIn("environment: production-worker", yaml)
        self.assertIn("PGSSLMODE: verify-full", yaml)
        script = textwrap.dedent(re.split(r"(?m)^        run: \|\s*\n", yaml, maxsplit=1)[1])
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            stub = directory / "python3"
            stub.write_text("""#!/bin/bash
set -eu
test -z "${SAL_GITHUB_READ_TOKEN+x}"
test -f "$PGSSLROOTCERT"
test "$#" -eq 5
test "$*" = "-m swapnil_ai_labs.evidence_worker --$DISPATCH_ADAPTER --batch 1"
touch "$DISPATCH_CALLED"
""")
            stub.chmod(0o700)
            marker = directory / "dispatched"
            env = {
                **os.environ,
                "PATH": f"{directory}:{os.environ['PATH']}",
                "EVENT_NAME": "workflow_dispatch",
                "REQUESTED_BATCH": "4",
                "REQUESTED_MODE": mode,
                "DISPATCH_ADAPTER": adapter,
                "PGHOST": "localhost",
                "PGUSER": "sal_hourly_worker.fixture",
                "PGPASSWORD": "disposable",
                "WORKER_CA": "disposable",
                "SAL_GITHUB_READ_TOKEN": "disposable",
                "DISPATCH_CALLED": str(marker),
            }
            subprocess.run(["bash", "-c", script], env=env, check=True, timeout=10)
            self.assertTrue(marker.exists())


if __name__ == "__main__":
    unittest.main()
