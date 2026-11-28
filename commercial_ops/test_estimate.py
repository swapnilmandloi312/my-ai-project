import json
import subprocess
import sys
import unittest

from commercial_ops.estimate import PACKAGES, estimate


class EstimateTest(unittest.TestCase):
    def test_every_package_has_distinct_deliverables_and_acceptance(self):
        results = [
            estimate(key, tool_count=1, approved_data_mode="synthetic", hours=10,
                     cost_per_hour=50, price=package.minimum_price)
            for key, package in PACKAGES.items()
        ]
        self.assertEqual(len({r["deliverables"] for r in results}), len(PACKAGES))
        self.assertEqual(len({r["acceptance"] for r in results}), len(PACKAGES))
        for result in results:
            self.assertTrue(result["onboarding"])
            self.assertEqual(result["scope"]["access"], "read_only")
            self.assertEqual(result["status"], "internal_estimate")

    def test_scope_and_prices_are_validated(self):
        inputs = {"tool_count": 1, "approved_data_mode": "synthetic", "hours": 10,
                  "cost_per_hour": 50, "price": 1750}
        for key, value in (("tool_count", 2), ("approved_data_mode", "sensitive"),
                           ("hours", 0), ("cost_per_hour", -1), ("price", 3001),
                           ("price", 1499), ("tool_count", True)):
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                estimate("read-only-pilot", **{**inputs, key: value})

    def test_cli_outputs_labor_model_and_break_even_flag(self):
        result = subprocess.run(
            [sys.executable, "-m", "commercial_ops.estimate", "read-only-pilot",
             "--tools", "1", "--data", "approved-non-sensitive", "--hours", "50",
             "--cost-per-hour", "40", "--price", "1750"],
            check=True, capture_output=True, text=True,
        )
        report = json.loads(result.stdout)
        self.assertEqual(report["modeled_labor_cost"], 2000)
        self.assertEqual(report["contribution_before_nonlabor_costs"], -250)
        self.assertTrue(report["needs_pricing_review"])
