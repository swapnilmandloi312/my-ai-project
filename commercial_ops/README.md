# Commercial pilot workbench

Use the offline estimator to scope a founder-reviewed offer and return onboarding and acceptance checks.

| Package | Scope | Indicative USD |
| --- | --- | --- |
| Agent tool boundary review | Up to two read-only tools, authorization gaps and a remediation backlog | $750–1,500 |
| Read-only agent reliability pilot | One read-only tool, measured baseline and replay, rollback and handover | $1,500–3,000 |
| Agent evaluation package | Up to two read-only tools, versioned evaluation cases and evidence-linked scorecards | $1,000–2,500 |

The pilot range follows the [commercial discovery brief](../distribution/COMMERCIAL_PILOT.md). The other two ranges are internal pricing assumptions. Labor cost is modeled from the inputs. Contribution excludes infrastructure, taxes, payment fees and overhead.

```sh
python -m commercial_ops.estimate read-only-pilot --tools 1 --data synthetic \
  --hours 24 --cost-per-hour 50 --price 2000
python -m unittest -v commercial_ops.test_estimate
```

Copy the generated scope and onboarding checks into an internal engagement record. Attach written scope approval, baseline evidence, measured acceptance, and the handover record as those milestones are completed. Record revenue from an actual billing record separately from the estimate. Use only approved findings in case studies and public distribution.
