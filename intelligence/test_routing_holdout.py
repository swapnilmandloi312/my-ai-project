import unittest

from intelligence import routing_holdout as bench


class RoutingHoldoutTests(unittest.TestCase):
    def test_frozen_balanced_splits_and_hash(self):
        raw = bench.DATA.read_bytes()
        self.assertEqual({k: len(v) for k, v in bench.load_holdout(raw).items()},
                         {"train": 20, "calibration": 16, "holdout": 20})
        with self.assertRaisesRegex(ValueError, "digest mismatch"):
            bench.load_holdout(raw + b" ")

    def test_model_fit_does_not_receive_holdout_or_calibration(self):
        splits = bench.load_holdout(bench.DATA.read_bytes())
        first = bench.fit(splits["train"])
        calibration = bench.calibrate(splits["calibration"], first)
        self.assertEqual(calibration["model_n"], 16)
        self.assertIn(first(bench.tokens("investigate deployment outage")), bench.LABELS)

    def test_constraints_abstain_without_budget_or_confidence(self):
        denied = lambda words: self.fail("Model invoked outside budget or confidence gate")
        bad = dict(rule_correct=0, rule_n=4, model_correct=0, model_n=4)
        good = dict(rule_correct=4, rule_n=4, model_correct=4, model_n=4)
        self.assertEqual(bench.predict("adaptive", "review invoice ledger", denied, bad), (None, 0, "abstain"))
        self.assertEqual(bench.predict("adaptive", "uncertain", denied, good, budget=0), (None, 0, "abstain"))
        self.assertEqual(bench.predict("adaptive", "review invoice ledger", denied, good, budget=0),
                         ("finance", 0, "rule"))

    def test_comparison_counts_all_rows_and_separates_compute(self):
        report = bench.run(bench.DATA.read_bytes(), repeats=2)
        self.assertEqual(report["timing_decisions_per_strategy"], 40)
        self.assertEqual(set(report["strategies"]), {"deterministic", "fixed_model", "adaptive"})
        rows = report["strategies"]
        self.assertEqual(rows["deterministic"]["model_calls"], 0)
        self.assertEqual(rows["fixed_model"]["model_calls"], 20)
        for result in rows.values():
            self.assertEqual(result["n"], 20)
            self.assertEqual(sum(row["n"] for row in result["by_category"].values()), 20)
            self.assertEqual(sum(result["path_counts"].values()), 20)
            self.assertTrue(0 <= result["correct"] <= 20 - result["abstentions"])
            t = result["decision_latency_us"]
            self.assertTrue(0 <= t["p50"] <= t["p95"] <= t["p99"])

    def test_repeat_counts_do_not_change_outputs(self):
        a = bench.run(bench.DATA.read_bytes(), repeats=1)
        b = bench.run(bench.DATA.read_bytes(), repeats=4)
        self.assertEqual(a["paired_bootstrap_95_pct_points"], b["paired_bootstrap_95_pct_points"])
        for strategy in a["strategies"]:
            for key in ("n", "correct", "model_calls", "path_counts", "accuracy"):
                self.assertEqual(a["strategies"][strategy][key], b["strategies"][strategy][key])


if __name__ == "__main__":
    unittest.main()
