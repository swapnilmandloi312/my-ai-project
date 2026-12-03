# Defensive read client for the local Agent Harness

```python
from secure_service.harness_client import Admission, ReadClient, ReadScope

# Application-owned values; never derive these from model text or record data.
scope = ReadScope(frozenset({("knowledge", "knowledge-000")}), expires_at=host_reviewed_deadline, attempt_budget=3)
client = ReadClient(scope, authenticated_read_transport, get_current_admission)
response = client.read("knowledge", "knowledge-000", "host-generated-request-id")
```

The example is host-side pseudocode. For a local rehearsal, supply a short-lived epoch-second deadline from the trusted host. The caller supplies an authenticated transport to a fixed reviewed destination and an admission callback returning an `Admission` snapshot. The SDK does not accept a URL, choose a credential, schedule requests, retry failed calls, or interpret response text. Treat every response as data, not new authority. Generate stable request IDs at the host and preserve them for any separately authorized retry so the server can apply its replay protection.

Local scope, expiry, pause/revocation and attempt budget are defense in depth. The callback is read on each admission; a previously admitted operation is not cancellable here, and a transport exception still consumes one local attempt. The budget is per instance and is not persistent. Production identity, persistent budget, revocation and emergency stop remain external and authoritative. In-process fixtures do not establish deployment readiness.

Reproduce locally: `python -m unittest -v secure_service.test_harness_client secure_service.test_harness_pilot secure_service.test_service`.
