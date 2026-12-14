import unittest
from lead_gate import gate

def sample():
    return dict(company="Example", website="https://example.org", country="United Kingdom",
                person="Synthetic Person", role="Founder", email="person@example.org",
                role_source_url="https://example.org/team", email_source_url="https://example.org/team",
                signal="Synthetic launch", signal_source_url="https://example.org/news",
                offer="Example workflow", observed_at="2026-12-06", first_party_email_confirmed=True,
                current_role_confirmed=True, signal_confirmed=True, fit_score=90,
                mailbox_status="verified", compliance_status="cleared", history_checked=True)

class GateTests(unittest.TestCase):
    def test_ready_never_authorizes(self):
        result = gate(sample(), set(), set())
        self.assertEqual(result["status"], "review_ready")
        self.assertFalse(result["send_authorized"])
    def test_holds(self):
        for key, value in [("email", "info@example.org"), ("country", "China"),
                           ("mailbox_status", "unknown"), ("compliance_status", "unknown"),
                           ("email_source_url", ""), ("fit_score", 79), ("history_checked", False),
                           ("first_party_email_confirmed", False), ("email", "person@other.org")]:
            lead = sample()
            lead[key] = value
            self.assertEqual(gate(lead, set(), set())["status"], "held", key)
    def test_suppression_and_duplicates(self):
        self.assertEqual(gate(sample(), {"example.org"}, set())["status"], "held")
        seen = set()
        self.assertEqual(gate(sample(), set(), seen)["status"], "review_ready")
        self.assertEqual(gate(sample(), set(), seen)["status"], "held")
if __name__ == "__main__":
    unittest.main()
