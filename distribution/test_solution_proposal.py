import copy
import unittest
from datetime import date
from unittest.mock import patch

from distribution.solution_proposal import draft


class InternalProposal(unittest.TestCase):
    def setUp(self):
        self.data = {"company_domain": "example.com", "workflow": "customer_onboarding",
            "signal": {"url": "https://careers.example.com/openings/onboarding", "kind": "hiring",
                "observed_on": "2026-12-01", "observation": "Demo company lists an onboarding role.",
                "reviewed_first_party": True}, "value_assumptions": None}
        self.now = date(2026, 12, 3)

    def test_eligible_without_sending_or_claiming_roi(self):
        packet = draft(self.data, self.now)
        self.assertEqual("ready_for_internal_review", packet["decision"])
        self.assertEqual("not_estimated", packet["value"]["status"])
        self.assertFalse(packet["handoff"]["automatic_send"])
        self.assertTrue(packet["handoff"]["requires_human_approval"])
        self.assertIn("rollback", packet)

    def test_company_dedupe_and_opt_out(self):
        packet = draft(self.data, self.now, ["EXAMPLE.COM"], ["example.com."])
        self.assertEqual("blocked", packet["decision"])
        self.assertEqual(["domain_opted_out", "domain_already_in_pipeline"], packet["reasons"])

    def test_stale_unreviewed_signal(self):
        self.data["signal"]["observed_on"] = "2026-10-01"
        self.data["signal"]["reviewed_first_party"] = False
        self.assertEqual(["signal_needs_refresh", "signal_not_independently_reviewed"],
                         draft(self.data, self.now)["reasons"])

    def test_spoofed_and_untrusted_urls(self):
        for bad in ("http://example.com/a", "https://example.com.evil.test/a", "https://example.com@evil.test/a",
                    "https://evil.test@example.com/a", "https://example.com/a?track=1", "https://example.com:443/a"):
            with self.subTest(url=bad), self.assertRaises(ValueError):
                candidate = copy.deepcopy(self.data)
                candidate["signal"]["url"] = bad
                draft(candidate, self.now)

    def test_future_and_contact_data(self):
        self.data["signal"]["observed_on"] = "2026-12-04"
        with self.assertRaises(ValueError):
            draft(self.data, self.now)
        self.data["signal"]["observed_on"] = "2026-12-01"
        self.data["signal"]["observation"] = "Write to email@example.com"
        with self.assertRaises(ValueError):
            draft(self.data, self.now)

    def test_value_math_is_hypothetical(self):
        self.data["value_assumptions"] = {
            "cases_per_month": 120, "manual_minutes_per_case": 5, "automation_share": 0.4}
        value = draft(self.data, self.now)["value"]
        self.assertEqual(4.0, value["potential_hours_per_month"])
        self.assertEqual("hypothetical_not_validated", value["status"])
        self.assertIsNone(value["verified_roi"])
        self.data["value_assumptions"]["automation_share"] = 1.1
        with self.assertRaises(ValueError):
            draft(self.data, self.now)

    def test_key_stable_after_research_refresh(self):
        first = draft(self.data, self.now)["proposal_key"]
        self.data["signal"]["observed_on"] = "2026-12-02"
        self.assertEqual(first, draft(self.data, self.now)["proposal_key"])
        self.data["workflow"] = "finance_operations"
        self.assertNotEqual(first, draft(self.data, self.now)["proposal_key"])

    def test_network_is_not_used(self):
        with patch("socket.create_connection", side_effect=AssertionError("network used")):
            self.assertFalse(draft(self.data, self.now)["handoff"]["automatic_send"])


if __name__ == "__main__":
    unittest.main()
