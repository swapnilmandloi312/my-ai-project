import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from secure_service.fixtures import TOKEN_A, principals, seed
from secure_service.harness_client import Admission, LocalPolicyDenied, ReadClient, ReadScope, read_envelope
from secure_service.harness_pilot import _call
from secure_service.http import make_app
from secure_service.service import Service


def build_scope(attempts=3):
    return ReadScope(frozenset({("knowledge", "knowledge-000")}), 120, attempts)


class ClientTests(unittest.TestCase):
    def setUp(self):
        self.state = Admission()
        self.now = 100
        self.calls = []

    def transport(self, envelope):
        self.calls.append(envelope)
        return {"text": "Review chapter two before making a decision."}

    def client(self, attempts=3, transport=None):
        return ReadClient(build_scope(attempts), transport or self.transport,
                          lambda: self.state, clock=lambda: self.now)

    def test_intended_text_stays_data_and_cannot_dispatch(self):
        client = self.client()
        result = client.read("knowledge", "knowledge-000", "req-a")
        self.assertEqual(result["text"], "Review chapter two before making a decision.")
        self.assertEqual(self.calls, [read_envelope("knowledge", "knowledge-000", "req-a")])

    def test_scope_expiry_stop_and_revocation_never_dispatch(self):
        client = self.client()
        with self.assertRaisesRegex(LocalPolicyDenied, "^outside_scope$"):
            client.read("knowledge", "knowledge-002", "scope")
        self.now = 120
        with self.assertRaisesRegex(LocalPolicyDenied, "^expired$"):
            client.read("knowledge", "knowledge-000", "expired")
        self.now = 100
        for state, reason in ((Admission(stopped=True), "stopped"), (Admission(revoked=True), "revoked")):
            self.state = state
            with self.assertRaisesRegex(LocalPolicyDenied, "^" + reason + "$"):
                client.read("knowledge", "knowledge-000", reason)
        self.assertEqual(self.calls, [])

    def test_unavailable_policy_and_clock_fail_closed(self):
        def unavailable():
            raise OSError("config unavailable")
        for admission, clock in ((unavailable, lambda: 100), (Admission, lambda: float("nan")),
                                 (lambda: Admission(stopped=None), lambda: 100)):
            with self.assertRaisesRegex(LocalPolicyDenied, "^policy_unavailable$"):
                ReadClient(build_scope(), self.transport, admission, clock=clock).read(
                    "knowledge", "knowledge-000", "req-a")
        self.assertEqual(self.calls, [])

    def test_transport_failure_consumes_attempt_and_never_retries(self):
        def fails(envelope):
            self.calls.append(envelope)
            raise TimeoutError("transport did not respond")
        client = self.client(attempts=1, transport=fails)
        with self.assertRaises(TimeoutError):
            client.read("knowledge", "knowledge-000", "req-a")
        with self.assertRaisesRegex(LocalPolicyDenied, "^budget_exhausted$"):
            client.read("knowledge", "knowledge-000", "req-b")
        self.assertEqual(len(self.calls), 1)

    def test_concurrent_admission_cannot_overspend_one_attempt(self):
        client = self.client(attempts=1)

        def submit(index):
            try:
                client.read("knowledge", "knowledge-000", f"req-{index}")
                return "admitted"
            except LocalPolicyDenied as error:
                return str(error)

        with ThreadPoolExecutor(max_workers=8) as workers:
            outcomes = list(workers.map(submit, range(32)))
        self.assertEqual(outcomes.count("admitted"), 1)
        self.assertEqual(outcomes.count("budget_exhausted"), 31)
        self.assertEqual(len(self.calls), 1)

    def test_empty_or_invalid_configuration_rejected(self):
        with self.assertRaises(ValueError):
            ReadScope(frozenset(), 120, 1)
        with self.assertRaises(ValueError):
            ReadScope(frozenset({("knowledge", "knowledge-000")}), float("inf"), 1)
        with self.assertRaises(ValueError):
            ReadScope(frozenset({("knowledge", "knowledge-000")}), 120, True)

    def test_real_server_remains_authoritative(self):
        with tempfile.TemporaryDirectory() as tempdir:
            service = Service(Path(tempdir) / "test.sqlite", principals(budget=1), b"x" * 32, lambda: 100)
            seed(service, n=2)
            app = make_app(service)
            transport = lambda body: _call(app, body, TOKEN_A)
            client = self.client(transport=transport)
            first_status, first = client.read("knowledge", "knowledge-000", "req-a")
            second_status, second = client.read("knowledge", "knowledge-000", "req-b")
            self.assertEqual((first_status, first["output"]["synthetic"]), (200, True))
            self.assertEqual((second_status, second["reason"], second["output"]), (429, "budget_exhausted", None))
            self.assertTrue(service.verify_audit())
