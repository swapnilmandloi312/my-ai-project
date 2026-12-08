import unittest
from unittest.mock import patch

from swapnil_ai_labs import evidence_worker


class WorkerFailureStageTests(unittest.TestCase):
    @patch("swapnil_ai_labs.evidence_worker.sql", side_effect=RuntimeError("private database details"))
    def test_claim_failure_is_redacted(self, _sql):
        with self.assertRaisesRegex(RuntimeError, "^claim$"):
            evidence_worker.run_one()

    @patch("swapnil_ai_labs.evidence_worker.execute_read_only", return_value={})
    @patch("swapnil_ai_labs.evidence_worker.encode_deliverable", return_value="{}")
    @patch("swapnil_ai_labs.evidence_worker.sql")
    def test_finish_failure_is_redacted(self, sql, _encode, _execute):
        sql.side_effect = [
            '{"id":"00000000-0000-0000-0000-000000000001","lease_id":"00000000-0000-0000-0000-000000000002","tool":"git_revision","category":"engineering","evidence":{}}',
            RuntimeError("private database details"),
        ]
        with self.assertRaisesRegex(RuntimeError, "^finish$"):
            evidence_worker.run_one()

    @patch("swapnil_ai_labs.evidence_worker.execute_read_only", return_value={})
    @patch("swapnil_ai_labs.evidence_worker.encode_deliverable", return_value="{}")
    @patch("swapnil_ai_labs.evidence_worker.sql")
    def test_lease_rejection_remains_failure(self, sql, _encode, _execute):
        sql.side_effect = [
            '{"id":"00000000-0000-0000-0000-000000000001","lease_id":"00000000-0000-0000-0000-000000000002","tool":"git_revision","category":"engineering","evidence":{}}',
            "f",
        ]
        with self.assertRaisesRegex(RuntimeError, "^lease_rejected$"):
            evidence_worker.run_one()

    @patch("sys.argv", ["evidence_worker"])
    @patch("swapnil_ai_labs.evidence_worker.run_one", side_effect=RuntimeError("private error"))
    def test_cli_does_not_emit_arbitrary_exception(self, _run):
        with self.assertRaisesRegex(SystemExit, "^evidence worker failed: unexpected$"):
            evidence_worker.main()

    def test_scheduled_failure_stage_remains_bounded_and_next_route_runs(self):
        for stage in ("claim", "finish", "lease_rejected", "source"):
            with self.subTest(stage=stage), patch.object(
                evidence_worker, "run_one",
                side_effect=[evidence_worker.WorkerStageError(stage), "stored", "stored"],
            ) as run, patch("builtins.print") as log:
                self.assertTrue(evidence_worker.run_scheduled_operations(3))
                self.assertEqual([next(iter(c.kwargs)) for c in run.call_args_list],
                                 ["operations", "developer_docs", "operations"])
                log.assert_called_once_with(f"scheduled operations worker failed: {stage}")

    def test_scheduled_untrusted_exception_is_not_a_stage(self):
        for error in (RuntimeError("secret"), RuntimeError("claim"),
                      evidence_worker.WorkerStageError("secret")):
            with self.subTest(error=type(error)), patch.object(
                evidence_worker, "run_one", side_effect=["stored", error],
            ) as run, patch("builtins.print") as log:
                self.assertTrue(evidence_worker.run_scheduled_operations(2))
                self.assertEqual(run.call_count, 2)
                log.assert_called_once_with("scheduled developer_docs worker failed")

    @patch("swapnil_ai_labs.evidence_worker.leased_deliverable", side_effect=RuntimeError("private source details"))
    @patch("swapnil_ai_labs.evidence_worker.sql", return_value='{"id":"00000000-0000-0000-0000-000000000001","lease_id":"00000000-0000-0000-0000-000000000002","tool":"workspace_operations","category":"finance","evidence":{}}')
    def test_source_failure_is_redacted(self, _sql, _source):
        with self.assertRaisesRegex(evidence_worker.WorkerStageError, "^source$"):
            evidence_worker.run_one(operations=True)

if __name__ == "__main__":
    unittest.main()
