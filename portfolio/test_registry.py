"""Portfolio register contract tests (standard library only)."""
import copy
import json
import unittest

from portfolio.registry import REGISTER, ready_drafts, validate
from swapnil_ai_labs.forty_profiles import PROFILES


class PortfolioTest(unittest.TestCase):
    def setUp(self):
        self.register = json.loads(REGISTER.read_text(encoding="utf-8"))

    def test_seed_and_review_dependency(self):
        tasks = validate(self.register, PROFILES)
        self.assertEqual(len(tasks), 10)
        ready = ready_drafts(tasks)
        self.assertEqual(len(ready), 5)
        self.assertEqual({item["status"] for item in ready}, {"pending"})
        first = "portfolio-obs-verified-cohort"
        after_review = ready_drafts(tasks, [first])
        self.assertIn("portfolio-obs-recovery-baseline", {item["task_id"] for item in after_review})
        self.assertNotIn(first, {item["task_id"] for item in after_review})

    def test_unknown_review_and_review_bypass_rejected(self):
        tasks = validate(self.register, PROFILES)
        for task_id in ("unknown", "portfolio-obs-recovery-baseline"):
            with self.assertRaises(ValueError):
                ready_drafts(tasks, [task_id])

    def test_cycle_and_missing_dependency_rejected(self):
        pair = self.register["initiatives"][0]["tasks"]
        for dependency in (pair[1]["id"], "not-registered"):
            invalid = copy.deepcopy(self.register)
            invalid["initiatives"][0]["tasks"][0]["depends_on"] = [dependency]
            with self.assertRaises(ValueError):
                validate(invalid, PROFILES)

    def test_unknown_owner_unverified_acceptance_and_missing_evidence_rejected(self):
        for field, value in (("owner", "not-registered"), ("evidence_refs", ["not-found.md"]),
                             ("evidence_refs", ["../../outside.md"]), ("scope", "")):
            invalid = copy.deepcopy(self.register)
            invalid["initiatives"][0]["tasks"][0][field] = value
            with self.assertRaises(ValueError):
                validate(invalid, PROFILES)
        self.register["initiatives"][0]["tasks"][0]["acceptance"]["requires_independent_review"] = False
        with self.assertRaises(ValueError):
            validate(self.register, PROFILES)

    def test_duplicate_task_rejected(self):
        pair = self.register["initiatives"][0]["tasks"]
        pair[1]["id"] = pair[0]["id"]
        with self.assertRaises(ValueError):
            validate(self.register, PROFILES)


if __name__ == "__main__":
    unittest.main()
