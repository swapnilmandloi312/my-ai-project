import json
import os
import stat
import tempfile
import unittest
from pathlib import Path

from research.retrieval_review import benchmark, review_files, verify_review, write_review


REVISION = "a" * 40


class ReviewBundleTests(unittest.TestCase):
    def test_stratified_results_and_control_conditions(self):
        rows = benchmark()
        self.assertEqual(len(rows), 648)
        self.assertEqual(len({(r["case"], r["budget"], r["method"]) for r in rows}), 648)
        self.assertTrue(all(r["words"] <= r["budget"] for r in rows))
        self.assertFalse(any(r["target_hit"] for r in rows if r["scenario"] == "oversized"))
        exact = [r for r in rows if r["scenario"] == "exact" and r["method"] == "bm25"]
        self.assertTrue(all(r["target_hit"] for r in exact))
        self.assertEqual(rows, benchmark())

    def test_bundle_contents_are_reproducible_and_private(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "review"
            write_review(root, REVISION)
            verify_review(root, REVISION)
            self.assertEqual((root / "results.jsonl").read_bytes(), review_files(REVISION)["results.jsonl"])
            self.assertEqual(json.loads((root / "manifest.json").read_text())["source_revision"], REVISION)
            if os.name == "posix":
                self.assertEqual(stat.S_IMODE(root.stat().st_mode), 0o700)
                self.assertTrue(all(stat.S_IMODE(p.stat().st_mode) == 0o600 for p in root.iterdir()))
            with self.assertRaises(FileExistsError):
                write_review(root, REVISION)
            (root / "REVIEW.md").write_text("edited")
            with self.assertRaisesRegex(ValueError, "differs from reproduction"):
                verify_review(root, REVISION)
