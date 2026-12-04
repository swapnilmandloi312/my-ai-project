# Strategic initiative register

The versioned register assigns the five initiatives to registered agent categories and records a first deliverable and dependent follow-on for each. Repository references are baselines, not assertions of production acceptance. KPI targets are acceptance requirements, not reported results.

From the repository root:

```sh
python -m unittest -v portfolio.test_registry
python -m portfolio.registry
python -m portfolio.registry --reviewed portfolio-obs-verified-cohort
```

The CLI projects only advisory, dependency-ready **pending** rows in the shape used by the existing company task ledger. `--reviewed` expects a task ID from an independently reviewed ledger; it does not validate a production receipt or grant execution authority. The dependency check still rejects orphaned review IDs. The task IDs stay stable across runs. Proposed rows do not execute, call customers, use providers, create ledger records, or change production permissions. If a trusted operator adds them to the existing workspace task ledger, preserve its current permission gates, idempotency on workspace plus task ID, dependency relationships and independent review process. Keep the register's scope and acceptance protocol attached to any submitted task.

Do not store customer evidence or actual sensitive execution telemetry in this public register. Existing task and evidence stores remain the source for operational outcomes.
