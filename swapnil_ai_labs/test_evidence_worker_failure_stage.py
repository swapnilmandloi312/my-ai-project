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


if __name__ == "__main__":
    unittest.main()
