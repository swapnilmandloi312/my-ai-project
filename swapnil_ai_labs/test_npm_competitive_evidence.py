import json
import unittest
from unittest.mock import patch

from swapnil_ai_labs.npm_competitive_evidence import HOST, MAX_BYTES, package_comparison


class NpmCompetitiveEvidenceTest(unittest.TestCase):
    @patch("swapnil_ai_labs.npm_competitive_evidence.http.client.HTTPSConnection")
    def test_comparison_verifies_scope_and_returns_equal_period_counts(self, https):
        connection = https.return_value
        response = connection.getresponse.return_value
        response.status = 200
        start, end = "2025-01-01", "2025-01-07"
        response.read.side_effect = [
            json.dumps({"package": name, "start": start, "end": end, "downloads": value}).encode()
            for name, value in [("react", 20), ("@scope/preact", 10)]
        ]
        result = package_comparison("react", "@scope/preact", start, end)
        self.assertEqual(result["first_minus_second_downloads"], 10)
        self.assertEqual([p["package"] for p in result["packages"]], ["react", "@scope/preact"])
        self.assertEqual(https.call_count, 2)
        self.assertEqual(response.read.call_args.args, (MAX_BYTES + 1,))
        self.assertEqual(connection.request.call_args.args, ("GET", f"/downloads/point/{start}:{end}/@scope/preact"))
        self.assertEqual(https.call_args.args, (HOST,))

    @patch("swapnil_ai_labs.npm_competitive_evidence.http.client.HTTPSConnection")
    def test_rejects_unapproved_inputs_before_network(self, https):
        for args in [
            ("../react", "preact", "2025-01-01", "2025-01-07"),
            ("react", "react", "2025-01-01", "2025-01-07"),
            ("react", "preact", "2025-01-01", "2025-02-01"),
            ("react", "preact", "2025-02-29", "2025-03-01"),
        ]:
            with self.subTest(args=args), self.assertRaises(ValueError):
                package_comparison(*args)
        https.assert_not_called()

    @patch("swapnil_ai_labs.npm_competitive_evidence.http.client.HTTPSConnection")
    def test_response_for_a_different_package_is_rejected(self, https):
        response = https.return_value.getresponse.return_value
        response.status = 200
        response.read.return_value = b'{"package":"other","start":"2025-01-01","end":"2025-01-07","downloads":10}'
        with self.assertRaisesRegex(ValueError, "does not match"):
            package_comparison("react", "preact", "2025-01-01", "2025-01-07")
        https.assert_called_once()


if __name__ == "__main__":
    unittest.main()
