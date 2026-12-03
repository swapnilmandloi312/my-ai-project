import json
import unittest
from unittest.mock import patch

from swapnil_ai_labs.world_bank_evidence import HOST, MAX_BYTES, indicator_quality, market_indicator


class WorldBankEvidenceTest(unittest.TestCase):
    @patch("swapnil_ai_labs.world_bank_evidence.http.client.HTTPSConnection")
    def test_missing_values_are_preserved_and_request_is_scoped(self, https):
        response = https.return_value.getresponse.return_value
        response.status = 200
        response.read.return_value = json.dumps([
            {"pages": 1},
            [{"countryiso3code": "IND", "indicator": {"id": "IT.NET.USER.ZS"},
              "date": "2022", "value": 48.7}],
        ]).encode()
        result = market_indicator("IND", "IT.NET.USER.ZS", 2021, 2023)
        self.assertEqual(result["latest_observed"], {"year": 2022, "value": 48.7})
        self.assertEqual([row["value"] for row in result["observations"]], [None, 48.7, None])
        https.assert_called_once_with(HOST, timeout=8)
        method, path = https.return_value.request.call_args.args
        self.assertEqual(method, "GET")
        self.assertIn("/country/IND/indicator/IT.NET.USER.ZS?", path)
        self.assertIn("source=2", path)
        response.read.assert_called_once_with(MAX_BYTES + 1)

        response.read.return_value = json.dumps([
            {"pages": 1},
            [{"countryiso3code": "USA", "indicator": {"id": "IT.NET.USER.ZS"},
              "date": "2022", "value": 48.7}],
        ]).encode()
        with self.assertRaisesRegex(ValueError, "does not match"):
            market_indicator("IND", "IT.NET.USER.ZS", 2021, 2023)

    @patch("swapnil_ai_labs.world_bank_evidence.http.client.HTTPSConnection")
    def test_rejects_unbounded_requests_without_network(self, https):
        for args in [
            ("../", "SP.POP.TOTL", 2022, 2023),
            ("IND", "unsupported", 2022, 2023),
            ("IND", "SP.POP.TOTL", 2000, 2023),
            ("IND", "SP.POP.TOTL", True, 2023),
        ]:
            with self.subTest(args=args), self.assertRaises(ValueError):
                market_indicator(*args)
        https.assert_not_called()

    @patch("swapnil_ai_labs.world_bank_evidence.http.client.HTTPSConnection")
    def test_retries_only_transient_failures_and_closes_connections(self, https):
        connection = https.return_value
        response = connection.getresponse.return_value
        response.status = 200
        response.read.return_value = b'[{"pages":1},[]]'
        connection.getresponse.side_effect = [TimeoutError(), response]
        self.assertIsNone(market_indicator("IND", "SP.POP.TOTL", 2020, 2020)["latest_observed"])
        self.assertEqual(https.call_count, 2)
        self.assertEqual(connection.close.call_count, 2)

        https.reset_mock()
        connection.getresponse.side_effect = [TimeoutError(), TimeoutError()]
        with self.assertRaisesRegex(ValueError, "data request failed"):
            market_indicator("IND", "SP.POP.TOTL", 2020, 2020)
        self.assertEqual(https.call_count, 2)

        https.reset_mock()
        connection.getresponse.side_effect = None
        response.status = 404
        with self.assertRaisesRegex(ValueError, "HTTP 404"):
            market_indicator("IND", "SP.POP.TOTL", 2020, 2020)
        https.assert_called_once_with(HOST, timeout=8)

    @patch("swapnil_ai_labs.world_bank_evidence.market_indicator")
    def test_quality_audit_distinguishes_missing_and_out_of_range_values(self, indicator):
        indicator.return_value = {
            "source": "World Bank", "source_url": "https://api.worldbank.org",
            "unit": "percent of population",
            "observations": [{"year": 2020, "value": 101}, {"year": 2021, "value": None},
                             {"year": 2022, "value": 0}],
        }
        result = indicator_quality("IND", "IT.NET.USER.ZS", 2020, 2022)
        self.assertEqual(result["expected_observations"], 3)
        self.assertEqual(result["observed"], 2)
        self.assertEqual(result["missing_years"], [2021])
        self.assertEqual(result["invalid_value_years"], [2020])
        self.assertEqual(result["quality_status"], "review_required")


if __name__ == "__main__":
    unittest.main()
