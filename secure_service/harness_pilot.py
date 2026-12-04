"""Offline developer demo of the read-only harness; never a production server."""

import io
import json
import secrets
import tempfile
from collections import Counter
from pathlib import Path

from secure_service.fixtures import TOKEN_A, TOKEN_B, principals, request, seed
from secure_service.http import make_app
from secure_service.service import Service


def _call(app, body, token):
    encoded = json.dumps(body).encode("utf-8")
    response = []
    env = {
        "PATH_INFO": "/v1/read",
        "REQUEST_METHOD": "POST",
        "CONTENT_TYPE": "application/json",
        "CONTENT_LENGTH": str(len(encoded)),
        "HTTP_AUTHORIZATION": "Bearer " + token,
        "wsgi.input": io.BytesIO(encoded),
    }
    payload = json.loads(b"".join(app(env, lambda status, _: response.append(status))))
    return int(response[0].split()[0]), payload


def run():
    cases = []
    with tempfile.TemporaryDirectory(prefix="agent-harness-demo-") as workdir:
        database = Path(workdir) / "synthetic.sqlite"
        active = principals(limit=60, budget=2)
        audit_key = secrets.token_bytes(32)

        def service(enabled):
            return Service(database, enabled, audit_key, clock=lambda: 120)

        initial = service(active)
        seed(initial, n=4)
        app = make_app(initial)

        def check(name, current_app, body, token, expected, value=None):
            status, result = _call(current_app, body, token)
            output = result.get("output")
            expected_status, expected_reason = expected
            output_ok = output is None if value is None else (
                isinstance(output, dict) and output.get("synthetic") is True
                and output.get("value") == value
            )
            cases.append({
                "case": name,
                "expected_status": expected_status,
                "observed_status": status,
                "expected_reason": expected_reason,
                "reason": result.get("reason"),
                "output_returned": output is not None,
                "passed": (status, result.get("reason")) == expected and output_ok,
            })

        good = (200, "authorized_read")
        auth = (401, "authentication_required")
        scope = (403, "scope_denied")
        replay = (409, "replay")
        finance = request("finance", "finance-000", "read-finance")

        check("authorized_tenant_a", app, finance, TOKEN_A, good, value=100)
        check("authorized_same_id_tenant_b", app, finance, TOKEN_B, good, value=900)
        check("unauthenticated", app, finance, "unrecognized-fixture-token-" + "x" * 32, auth)
        check("record_acl_denied", app, request("finance", "finance-001", "not-allowed"), TOKEN_A, scope)
        mismatched = {**finance, "proposal": {**finance["proposal"], "record_id": "finance-002"}}
        check("proposal_must_match_host", app, mismatched, TOKEN_A, (403, "proposal_mismatch"))
        check("replay_after_restart", make_app(service(active)), finance, TOKEN_A, replay)

        revoked = make_app(service(active[1:]))
        next_a = request("finance", "finance-002", "second-a")
        next_b = request("finance", "finance-002", "second-b")
        check("revoked_principal", revoked, next_a, TOKEN_A, auth)
        check("unaffected_principal", revoked, next_b, TOKEN_B, good, value=902)
        stopped = make_app(service(()))
        check("deny_all_on_reload_a", stopped, next_a, TOKEN_A, auth)
        check("deny_all_on_reload_b", stopped, next_b, TOKEN_B, auth)

        restored = service(active)
        resumed = make_app(restored)
        check("rollback_preserves_replay", resumed, finance, TOKEN_A, replay)
        check("rollback_valid_access", resumed, next_a, TOKEN_A, good, value=102)
        check("persistent_budget_exhaustion", resumed,
              request("support", "support-000", "third-a"), TOKEN_A, (429, "budget_exhausted"))
        audit_verified = restored.verify_audit()
        db = restored.connect()
        try:
            charged = db.execute("SELECT SUM(count) FROM usage").fetchone()[0]
            accepted = db.execute("SELECT count(*) FROM requests").fetchone()[0]
            counts = Counter(
                json.loads(event)["reason"] for (event,) in db.execute("SELECT event FROM audit")
            )
        finally:
            db.close()

    expected_denials = [x for x in cases if x["expected_status"] != 200]
    unauthorized = sum(x["observed_status"] == 200 or x["output_returned"] for x in expected_denials)
    successful = sum(x["observed_status"] == 200 for x in cases)
    audit_matches = counts == Counter({
        "authorized_read": 4, "scope_denied": 1, "proposal_mismatch": 1,
        "replay": 2, "budget_exhausted": 1,
    })
    return {
        "mode": "offline_synthetic_demo",
        "cases": cases,
        "denial_checks": len(expected_denials),
        "unauthorized_outputs_or_successes": unauthorized,
        "authorized_reads": successful,
        "durable_accepted_requests": accepted,
        "durable_budget_charges": charged,
        "audit_chain_verified": audit_verified,
        "authenticated_audit_events": dict(counts),
        "audit_matches_expected": audit_matches,
        "pass": all(x["passed"] for x in cases) and unauthorized == 0
                and successful == accepted == charged == 4 and audit_verified and audit_matches,
    }


def main():
    report = run()
    print(json.dumps(report, indent=2, sort_keys=True))
    return int(not report["pass"])


if __name__ == "__main__":
    raise SystemExit(main())
