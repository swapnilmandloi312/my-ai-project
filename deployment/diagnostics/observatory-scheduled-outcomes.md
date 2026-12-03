# AI Work Observatory: scheduled outcome cohorts

Run [observatory-scheduled-outcomes.sql](observatory-scheduled-outcomes.sql) as an authorized read-only SQL operator in the existing PostgreSQL workspace. Do not expose the private operations schema to the public API or paste results from customer-bearing workspaces into a public issue. This query emits aggregate counts and timings only.

This is an outcome measurement for the Supabase fallback, not a live dashboard endpoint, workload capacity test, quality review score, or count of operational agents. [production-cadence.sql](production-cadence.sql) measures run frequency and gaps; this diagnostic links admitted claims to deliveries and receipts for an outcome denominator.

## Definitions

- **Cohorts:** consecutive, half-open 24-hour windows by scheduler start, ending at least 15 minutes before observation. Offset 0 is the more recent cohort. Save the UTC observation cutoff with results. Prior windows are comparable on the 15-minute measure; newer or changed data, suppressed workload, or truncated scheduler history can change totals.
- **Claim:** one distinct workspace job in one fallback run, linked by a scheduler claim event. Successful scheduler ticks without claims contribute no outcomes.
- **Verified:** the scheduler succeeded, the delivery matched the event's lease and was persisted during execution, and the verifier's database-schedule receipt matched this category/job/run. **Verified within 15 minutes** uses scheduler start as the deadline anchor.
- **Other outcomes:** matching leased delivery without a receipt; recorded source failure during the scheduler run without a matching delivery; or unresolved without a matching delivery. None is accepted. The four outcomes are exclusive and add up to claims.
- **Latency:** delivery measures claim to matching persisted output. Verification measures persistence to verifier receipt. p95 is null with no matching observations; small samples and mixed workloads limit inference.
- **Unsupported metrics:** business quality, human intervention, causal recovery, cross-agent collaboration, hosted runner coverage and cost per delivery are not inferred. Those require separate attributable signals.

## Read-only verification

1. Run with an explicit `as_of` UTC timestamp. Confirm two cohort rows and that the four outcome counts sum to claims for each row.
2. Check per-agent claims and verified totals sum to their cohort totals and that the 15-minute verified count is no greater than verified or claims.
3. Substitute a nonexistent workspace slug. Both rows should report `workspace_found=false`, zero scheduler runs and claims, null rate and latencies, and an empty agent breakdown. These are not measurements of a real workspace.
4. Compare results with production cadence using the same run-time cohort and cutoff if performing further reconciliation. A difference in the default time windows is expected.
