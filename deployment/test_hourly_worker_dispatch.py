"""Exercise the actual hosted shell routing without real secrets or network."""

import json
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
    def test_hosted_admission_schedule_is_staggered_and_bounded(self):
        yaml = WORKFLOW.read_text()
        self.assertEqual(re.findall(r"(?m)^    - cron: '([^']+)'$", yaml), ["9,29,49 * * * *"])
        self.assertIn("group: swapnil-ai-labs-hourly-worker", yaml)
        self.assertIn("cancel-in-progress: false", yaml)
        self.assertIn("environment: production-worker", yaml)
        self.assertIn("github.ref == 'refs/heads/main'", yaml)
        self.assertIn("contents: read", yaml)
        self.assertIn("batch=4", yaml)
        self.assertIn("batch=2", yaml)

    def test_external_canaries_are_one_scoped_job_even_if_batch_four_is_requested(self):
        for mode, adapter in (("market-canary", "world-bank"), ("npm-canary", "npm"),
                              ("data-engineering-canary", "world-bank-quality"),
                              ("model-evaluation-canary", "model-eval"),
                              ("developer-docs-canary", "developer-docs")):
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
    if [[ "$3" == --scheduled-operations ]]; then return 1; fi
}
bash() { echo staging; }
psql() { return "$MATERIALIZE_STATUS"; }
OPERATIONS_HOURLY=true
EVIDENCE_HOURLY=true
EVIDENCE_SCHEDULES=true
""" + script[start:end]
        for materialize_status, expected in (
            ("0", ["--scheduled-operations --batch 2", "staging", "--public-github --batch 2"]),
            ("1", ["--scheduled-operations --batch 2", "staging"]),
        ):
            with self.subTest(materialize_status=materialize_status):
                run = subprocess.run(
                    ["bash", "-c", schedule],
                    env={**os.environ, "MATERIALIZE_STATUS": materialize_status},
                    capture_output=True, text=True, timeout=10,
                )
                self.assertEqual(run.returncode, 1, run.stderr)
                self.assertEqual(run.stdout.splitlines(), expected)

    @patch.dict(os.environ, {}, clear=True)
    def test_scheduled_docs_use_one_slot_and_return_idle_slot_to_operations(self):
        for batch, outcomes, routes in (
            (2, ["stored", "stored"], ["operations", "developer_docs"]),
            (4, ["stored", "stored", "stored", "stored"],
             ["operations", "developer_docs", "operations", "operations"]),
            (2, ["stored", "idle", "stored"], ["operations", "developer_docs", "operations"]),
            (2, ["idle", "stored"], ["operations", "developer_docs"]),
            (1, ["stored"], ["operations"]),
            (1, ["idle", "stored"], ["operations", "developer_docs"]),
        ):
            with self.subTest(batch=batch, outcomes=outcomes), patch.object(
                evidence_worker, "run_one", side_effect=outcomes
            ) as run:
                self.assertFalse(evidence_worker.run_scheduled_operations(batch))
                self.assertEqual([next(iter(c.kwargs)) for c in run.call_args_list], routes)

    def test_scheduled_docs_claim_error_is_charged_without_stopping_operations(self):
        with patch.object(evidence_worker, "run_one", side_effect=[
            "stored", RuntimeError("not for logs"), "stored"
        ]) as run, patch("builtins.print") as log:
            self.assertTrue(evidence_worker.run_scheduled_operations(3))
            self.assertEqual([next(iter(c.kwargs)) for c in run.call_args_list],
                             ["operations", "developer_docs", "operations"])
            log.assert_called_once_with("scheduled developer_docs worker failed")

    hosted = {"GITHUB_EVENT_NAME": "schedule", "GITHUB_RUN_ID": "123", "GITHUB_RUN_ATTEMPT": "1"}

    @patch.dict(os.environ, hosted, clear=True)
    def test_crossref_uses_at_most_one_spare_slot_after_operations_and_docs(self):
        for batch, outcomes, expected, failed in (
            (4, ["idle", "idle", "stored"], "odc", False),
            (2, ["idle", "stored", "idle"], "odc", False),
            (2, ["stored", "idle", "idle", "stored"], "odoc", False),
            (2, ["stored", "idle", "stored"], "odo", False),
            (4, ["stored"] * 4, "odoo", False),
            (1, ["idle", "stored"], "od", False),
            (2, ["idle", "idle", "adapter failed"], "odc", True),
            (2, ["idle", RuntimeError("private")], "od", True),
            (2, ["idle", "idle", RuntimeError("private")], "odc", True),
        ):
            with self.subTest(outcomes=outcomes), patch.object(
                evidence_worker, "run_one", side_effect=outcomes
            ) as run, patch("builtins.print") as log:
                self.assertEqual(evidence_worker.run_scheduled_operations(batch), failed)
                self.assertEqual([c.kwargs for c in run.call_args_list],
                                 [{dict(o="operations", d="developer_docs", c="crossref")[k]: True}
                                  for k in expected])
                self.assertNotIn("private", str(log.call_args_list))

    def test_no_crossref_fallback_with_token_or_missing_schedule_identity(self):
        for changes in ({"SAL_GITHUB_READ_TOKEN": "fixture"}, {"GITHUB_RUN_ID": ""},
                        {"GITHUB_RUN_ATTEMPT": ""}, {"GITHUB_RUN_ID": "bad"}, {"GITHUB_EVENT_NAME": "workflow_dispatch"}):
            with self.subTest(changes=changes), patch.dict(os.environ, {**self.hosted, **changes}, clear=True), patch.object(
                evidence_worker, "run_one", return_value="idle"
            ) as run:
                self.assertFalse(evidence_worker.run_scheduled_operations(4))
                self.assertEqual(run.call_count, 2)

    @patch.dict(os.environ, hosted, clear=True)
    def test_one_time_crossref_rpc_is_scoped_and_has_no_hosted_receipt(self):
        doi = "10.1093/mind/lix.236.433"
        job = {"id": "00000000-0000-0000-0000-000000000001",
               "lease_id": "00000000-0000-0000-0000-000000000002", "tool": "crossref_doi",
               "category": "research", "evidence": {"doi": doi}}
        for tool in ("crossref_doi", "git_revision"):
            with self.subTest(tool=tool), patch.object(evidence_worker, "sql", side_effect=[
                "null", "null", json.dumps({**job, "tool": tool}), "t"
            ]) as sql, patch.object(evidence_worker, "bibliography", return_value={"doi": doi}) as read, patch.object(
                evidence_worker, "execute_read_only"
            ) as broad, patch("builtins.print"):
                self.assertEqual(evidence_worker.run_scheduled_operations(2), tool != "crossref_doi")
                self.assertEqual(sql.call_count, 4)
                self.assertEqual(sql.call_args_list[2].args,
                                 ("SELECT CASE WHEN to_regprocedure('sal_ops.one_time_crossref_authority(sal_ops.jobs)') "
                                  "IS NOT NULL THEN coalesce(sal_ops.claim_crossref_evidence_job()::text,'null') ELSE 'null' END;",))
                self.assertFalse(sql.call_args_list[2].kwargs)
                self.assertIn("finish_evidence_job", sql.call_args.args[0])
                broad.assert_not_called()
                if tool == "crossref_doi":
                    read.assert_called_once_with(doi)
                else:
                    read.assert_not_called()

    def test_scheduled_mode_refuses_manual_dispatch(self):
        with patch("sys.argv", ["evidence_worker", "--scheduled-operations"]), patch.dict(
            os.environ, {"GITHUB_EVENT_NAME": "workflow_dispatch"}
        ), patch.object(evidence_worker, "run_one") as run, patch("sys.stderr"):
            with self.assertRaises(SystemExit) as error:
                evidence_worker.main()
            self.assertEqual(error.exception.code, 2)
            run.assert_not_called()

    def test_scheduled_docs_bind_run_and_attempt_to_the_claim(self):
        with patch.dict(os.environ, {
            "GITHUB_RUN_ID": "123", "GITHUB_RUN_ATTEMPT": "2", "GITHUB_EVENT_NAME": "schedule",
        }), patch.object(evidence_worker, "sql", return_value="null") as sql:
            self.assertEqual(evidence_worker.run_one(developer_docs=True), "idle")
            sql.assert_called_once_with(
                "SELECT coalesce(sal_ops.claim_hosted_developer_docs_evidence(:'run')::text,'null');",
                run="123:2",
            )

    def test_scheduled_docs_fail_closed_without_run_identity(self):
        with patch.dict(os.environ, {"GITHUB_EVENT_NAME": "schedule"}, clear=True), patch.object(
            evidence_worker, "sql"
        ) as sql:
            with self.assertRaisesRegex(evidence_worker.WorkerStageError, "^claim$"):
                evidence_worker.run_one(developer_docs=True)
            sql.assert_not_called()

    def test_manual_docs_keep_the_existing_one_time_claim(self):
        with patch.dict(os.environ, {"GITHUB_EVENT_NAME": "workflow_dispatch",
                                     "GITHUB_RUN_ID": "123", "GITHUB_RUN_ATTEMPT": "1"}), patch.object(
            evidence_worker, "sql", return_value="null"
        ) as sql:
            self.assertEqual(evidence_worker.run_one(developer_docs=True), "idle")
            sql.assert_called_once_with("SELECT coalesce(sal_ops.claim_developer_docs_job()::text,'null');")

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
