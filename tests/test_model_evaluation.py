import os
import unittest
from unittest.mock import patch

from swapnil_ai_labs.model_evaluation import evaluate_forecast


class ModelEvaluationTest(unittest.TestCase):
    @patch("swapnil_ai_labs.model_evaluation.market_indicator")
    def test_three_future_years_do_not_change_training_predictions(self, source):
        rows = [{"year": year, "value": 100 + (year - 2010) * 2} for year in range(2010, 2018)]
        source.return_value = {"source": "WDI", "source_url": "https://api.worldbank.org",
                               "unit": "people", "observations": rows}
        result = evaluate_forecast("IND", "SP.POP.TOTL", 2010, 2017)
        self.assertEqual(len(result["training"]), 5)
        self.assertEqual(result["scores"]["linear_trend"]["mean_absolute_error"], 0)
        self.assertEqual(result["scores"]["persistence"]["mean_absolute_error"], 4)
        rows[-1]["value"] += 100
        revised = evaluate_forecast("IND", "SP.POP.TOTL", 2010, 2017)
        self.assertNotEqual(result["dataset_sha256"], revised["dataset_sha256"])
        self.assertEqual([row["linear_trend"] for row in result["holdout"]],
                         [row["linear_trend"] for row in revised["holdout"]])
        rows[-1]["value"] = None
        with self.assertRaisesRegex(ValueError, "complete source"):
            evaluate_forecast("IND", "SP.POP.TOTL", 2010, 2017)

    @unittest.skipUnless(os.getenv("RUN_LIVE_MODEL_EVALUATION") == "1", "Live API test is opt-in")
    def test_live_world_bank_forecast(self):
        result = evaluate_forecast("IND", "SP.POP.TOTL", 2013, 2022)
        self.assertEqual(result["deliverable_type"], "temporal_forecast_model_evaluation")
        self.assertEqual([row["year"] for row in result["holdout"]], [2020, 2021, 2022])
        self.assertTrue(all(row["actual"] > 1_000_000_000 for row in result["holdout"]))
        self.assertEqual(len(result["dataset_sha256"]), 64)
        self.assertIn(result["lowest_holdout_mae"], result["scores"])
