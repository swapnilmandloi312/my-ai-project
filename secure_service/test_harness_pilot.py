import unittest

from secure_service.harness_pilot import run


class HarnessPilotTest(unittest.TestCase):
    def test_baseline_matrix(self):
        evidence = run()
        self.assertTrue(evidence["pass"], evidence)
        self.assertEqual(evidence["unauthorized_outputs_or_successes"], 0)
        self.assertEqual(evidence["denial_checks"], 9)
        self.assertEqual(evidence["authorized_reads"], 4)
        self.assertEqual(evidence["durable_budget_charges"], 4)
        self.assertEqual(evidence["durable_accepted_requests"], 4)
        self.assertTrue(evidence["audit_chain_verified"])
        self.assertTrue(evidence["audit_matches_expected"])

    def test_state_is_disposable(self):
        # Each run has a fresh database; no reliance on prior live state.
        self.assertEqual(run(), run())
