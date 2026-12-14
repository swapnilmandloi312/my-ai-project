import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from intelligence.memory import Memory
from intelligence import reviewed_routing as lesson
from intelligence import routing_holdout


class ReviewedRouting(unittest.TestCase):
    task = "Reconcile invoice and expense ledger for a research project"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "fixture.db"
        self.memory = Memory(self.path)
        self.addCleanup(self.memory.close)
        self.review = {
            "workspace": "demo", "decision": "approved", "purpose": lesson.PURPOSE,
            "evaluation_id": lesson.evaluate()["evaluation_id"],
            "author": "fixture-engineer", "reviewer": "fixture-reviewer",
        }

    def outcome(self, workspace="demo", now=8):
        return lesson.recommend(self.memory, workspace, self.task, authorized=True, now=now)

    def record(self, source="user_confirmed", **changes):
        value = json.dumps({**self.review, **changes})
        self.memory.put("demo", lesson.REVIEW_KEY, value, source, expires=20, now=5)

    def test_measured_reuse_across_sessions(self):
        results = lesson.evaluate()
        self.assertTrue(results["eligible"])
        self.assertEqual((results["holdout_cases"], results["champion"], results["challenger"]),
                         (20, [12, 20], [13, 14]))
        rows = routing_holdout.load_holdout(routing_holdout.DATA.read_bytes())
        self.assertFalse(any(routing_holdout.tokens(self.task) == routing_holdout.tokens(r["prompt"])
                             for split in rows.values() for r in split))
        baseline = self.outcome()
        self.record()
        reader = Memory(self.path)
        self.addCleanup(reader.close)
        later = lesson.recommend(reader, "demo", self.task, authorized=True, now=10)
        self.assertEqual([baseline["department"], later["department"]], ["finance", "finance"])
        self.assertEqual([baseline["classifier_calls"], later["classifier_calls"]], [1, 0])

    def test_cached_review_rejects_dataset_drift_before_recommendation(self):
        self.record()
        self.assertEqual(self.outcome()["strategy"], "adaptive")
        changed = Path(self.tmp.name) / "changed.json"
        changed.write_bytes(routing_holdout.DATA.read_bytes() + b" ")
        with patch.object(routing_holdout, "DATA", changed):
            with self.assertRaisesRegex(ValueError, "routing holdout digest mismatch"):
                self.outcome()
        self.assertEqual(self.outcome()["strategy"], "adaptive")

    def test_scoped_review_and_invalidation(self):
        for fields in [{"evaluation_id": "old"}, {"reviewer": "Fixture-Engineer"},
                       {"purpose": "execute"}, {"workspace": "another"}, {"decision": "revoked"}]:
            with self.subTest(fields=fields):
                self.record(**fields)
                self.assertEqual(self.outcome()["strategy"], "fixed_model")
        self.record(source="verified_host")
        self.assertEqual(self.outcome()["strategy"], "fixed_model")
        self.record()
        self.assertEqual(self.outcome("other")["strategy"], "fixed_model")
        self.assertEqual(self.outcome(now=20)["strategy"], "fixed_model")
        with self.assertRaises(PermissionError):
            lesson.recommend(self.memory, "demo", self.task, authorized=False, now=10)
