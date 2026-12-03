# Agent Harness as a Service: offline pilot

From the repository root using Python 3.11 or newer:

```sh
python -m secure_service.harness_pilot
python -m unittest -v secure_service.test_service secure_service.test_harness_pilot
```

The CLI runs a fixed synthetic trace through the existing `/v1/read` WSGI contract in-process, with no sockets, services, credentials to configure, or external API calls. It prints JSON and exits nonzero if any expected outcome changes. Successful payload values are validated but not printed. Each invocation creates a private temporary SQLite database, generates an ephemeral audit key, and removes the directory on exit.

## What the trace verifies

- Four authorized reads, including two tenants with the same record identifier, produce only their expected synthetic values.
- Nine negative checks cover authentication, record ACL, host/proposal binding, durable replay, principal removal, deny-all on configuration reload, and persistent budget exhaustion. Expected unauthorized executions or result payloads: zero.
- After scoped principal removal, the other principal still reads. After loading an empty principal set, neither principal reads. Reloading the original local configuration restores authorized access but does not reset replay records or budget. Exactly four successful requests persist and consume four budget units.
- The local authenticated decision audit matches nine expected events, and its HMAC chain verifies. The reference service rejects unauthenticated cases before appending to that audit; those outcomes are measured by the CLI, not misreported as DB audit entries.

## Rollback and teardown

This is a controlled local configuration-reload rehearsal, not a live emergency-stop mechanism. In this process, roll back by constructing a fresh service instance with the prior reviewed principal configuration against the **same** database and audit key. The CLI includes that step and demonstrates retained replay and budget state. It does not simulate an in-flight request, multi-replica synchronization, external audit anchoring, or production identity. Do not expose the fixture credentials or use this as a production certificate. Production gates remain in [the SOP](../docs/PRODUCTION_SOP.md).
