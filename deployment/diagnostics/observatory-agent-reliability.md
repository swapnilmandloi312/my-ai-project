# Agent reliability index, v1

Run [observatory-agent-reliability.sql](observatory-agent-reliability.sql) using an authorized read-only operations connection. Record its query version and explicit UTC `as_of` for comparison or reproduction. The input depends on retained scheduler history and receipts. Pair this report with [the 24-hour outcomes report](observatory-scheduled-outcomes.sql) for recent changes and [the cadence diagnostic](production-cadence.sql) for recurring frequency.

## Population and evidence

This covers the Supabase scheduled evidence fallback only, not GitHub-hosted runs, manual dispatches, business quality, or the overall agent population's reliability. It counts admitted jobs in a seven-day window ending 15 minutes before the cutoff. A success for the index needs an independent database-schedule receipt within 15 minutes of the scheduler start, linked to the matched persisted output and claim lease. Unauthorized, paused, idle and unadmitted work is outside the denominator.

The report displays all registered categories from the found workspace. A nonexistent workspace returns no agent entries. A known workspace with no matching scheduler records has status `no_scheduler_runs_observed`; this cannot distinguish no execution from expired history. With scheduler records but no admitted jobs for a category, `no_matching_claims` has a null rate and null index. A category with admitted jobs and no matching receipts has `claimed_no_verified_receipts`, an observed timely verification rate of zero, not proof that the workers always fail or never ran.

## Index and thresholds

`db_fallback_wilson_15m_v1` is 100 times the Wilson lower-bound formula using exact timely receipts divided by admitted claims and z=1.96 (z²=3.8416). Scores are withheld below 20 claims and are not combined across categories. This is a conservative descriptive score; temporally correlated or nonrepresentative workloads do not justify coverage guarantees or agent rankings. A 20/20 sample scores 83.89, not 100; 100 claims with 90 timely receipts score 82.56.

Latency is reported separately for claim-to-matched-delivery and claim-to-independent-verification. Their sample counts can differ. Quantiles use continuous interpolation and are withheld below the metric's matching sample floor: p50 requires 5, p95 requires 20, p99 requires 100. These are disclosure floors, not a statistical precision assurance. Timings exclude missing timestamps and therefore describe matched observations, not all attempted jobs.

## Read-only acceptance checks

- For each agent verify timely receipts ≤ receipts ≤ matched deliveries ≤ claims. Check the index is null below 20 claims and is in [0,100] otherwise. Verify no rank or score is inferred from registration.
- Re-run with a nonexistent workspace slug; expect an empty agent array. Re-run the actual slug with a cutoff preceding any retained history; expect explicit no-scheduler-observation status, zero claims, and null rates/latencies, not failure rates.
- Evaluate the scoring and quantile boundary branches with isolated read-only fixture rows at 4, 5, 19, 20 and 100 matched samples. Include 20 claims with no receipts, an empty cohort, and late independent receipts. Keep fixture results separate from all operational evidence.
