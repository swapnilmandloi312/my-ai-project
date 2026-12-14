import unittest
from dataclasses import replace
from swapnil_ai_labs.autonomy_policy_contract import Policy, eligible
from swapnil_ai_labs.forty_profiles import PROFILES

class AutonomyPolicyTests(unittest.TestCase):
    def test_all_categories_and_denials(self):
        self.assertEqual(len(PROFILES), 40)
        for category in PROFILES:
            policy = Policy("workspace", category, "evidence", "aggregate", 24, 3600, 120)
            request = dict(workspace="workspace", category=category, tool="evidence",
                data_scope="aggregate", stopped=False, paused=False, runs=0,
                elapsed_seconds=3600, requested_seconds=60, cost_micros=0,
                risk="low", operation="read_only")
            self.assertTrue(eligible(policy, **request))
            for key, value in dict(workspace="other", category="unknown",
                tool="other", data_scope="private", stopped=True, paused=True,
                runs=24, elapsed_seconds=3599, requested_seconds=121,
                cost_micros=1, risk="high", operation="write").items():
                with self.subTest(category=category, key=key):
                    self.assertFalse(eligible(policy, **{**request, key:value}))
            self.assertFalse(eligible(policy, **{**request, "cost_micros":False}))
            self.assertFalse(eligible(replace(policy, max_runs=25), **request))
            for key in ("workspace", "category", "tool", "data_scope", "risk", "operation"):
                for malformed in ([], {}, None, 1, True, ""):
                    with self.subTest(category=category, key=key, malformed=malformed):
                        self.assertFalse(eligible(policy, **{**request, key: malformed}))
            for key in ("workspace", "category", "tool", "data_scope"):
                self.assertFalse(eligible(replace(policy, **{key: []}), **request))
