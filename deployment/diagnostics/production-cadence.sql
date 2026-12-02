-- Read-only benchmark. Run as an authorized database reader of cron and sal_ops.
-- Set observed_until to an explicit UTC instant when reproducing a prior report.
-- The fixed workspace and cron job below are a pair. Successful runs can include
-- idle cycles. Peak verified output and observed gaps do not establish quota maxima
-- or a guarantee of hourly output for a category. The spend ledger is lifetime.
WITH parameters AS (
  SELECT 'swapnil-ai-labs'::text AS workspace_slug,
         statement_timestamp() AS observed_until,
         interval '24 hours' AS lookback
), workspace AS (
  SELECT w.id FROM sal_ops.workspaces w JOIN parameters p ON p.workspace_slug=w.slug
), runs AS (
  SELECT r.runid,r.status,r.start_time,r.end_time
  FROM cron.job_run_details r JOIN cron.job s ON s.jobid=r.jobid
  CROSS JOIN parameters p
  WHERE s.jobname='swapnil-ai-labs-database-evidence-fallback'
    AND EXISTS(SELECT FROM workspace)
    AND r.start_time>=p.observed_until-p.lookback AND r.start_time<p.observed_until
    AND (r.end_time IS NULL OR r.end_time<=p.observed_until)
), claims AS (
  SELECT DISTINCT r.runid,j.id AS job_id,j.category,e.detail->>'lease' AS lease,
    d.stored_at,
    EXISTS (
      SELECT FROM sal_ops.verified_scheduled_evidence v CROSS JOIN parameters p
      WHERE v.workspace_id=j.workspace_id AND v.job_id=j.id AND v.category=j.category
        AND v.provenance='database_schedule'
        AND v.run_id='9'||lpad(r.runid::text,18,'0')||':1'
        AND v.verified_at>=d.stored_at AND v.verified_at<=p.observed_until
    ) AND j.state='succeeded' AND r.status='succeeded'
      AND d.commit_lease::text=e.detail->>'lease'
      AND d.stored_at BETWEEN r.start_time AND r.end_time AS independently_verified
  FROM runs r
  JOIN sal_ops.job_events e ON e.event='database_scheduled_claim' AND e.detail->>'run_id'=r.runid::text
  JOIN workspace w ON w.id=e.workspace_id
  JOIN sal_ops.jobs j ON (j.workspace_id,j.id)=(e.workspace_id,e.job_id)
  LEFT JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
  WHERE j.service_policy_id IS NOT NULL AND e.recorded_at>=r.start_time
    AND (r.end_time IS NULL OR e.recorded_at<=r.end_time)
), per_run AS (
  SELECT r.runid,r.status,extract(epoch FROM r.end_time-r.start_time) AS seconds,
    count(DISTINCT c.job_id) AS claims,
    count(DISTINCT c.job_id) FILTER(WHERE c.independently_verified) AS verified
  FROM runs r LEFT JOIN claims c USING(runid)
  GROUP BY r.runid,r.status,r.start_time,r.end_time
), verified_slots AS (
  SELECT DISTINCT c.category,r.runid,r.start_time
  FROM claims c JOIN runs r USING(runid) WHERE c.independently_verified
), gaps AS (
  SELECT category,extract(epoch FROM start_time-lag(start_time) OVER (PARTITION BY category ORDER BY start_time,runid))/60 AS minutes
  FROM verified_slots
), per_category AS (
  SELECT category,count(*) AS scheduled_receipts,round(max(minutes)::numeric,3) AS max_gap_minutes
  FROM gaps GROUP BY category
)
SELECT p.workspace_slug,p.observed_until-p.lookback AS window_start,p.observed_until AS window_end,
  (SELECT count(*) FROM workspace)=1 AS workspace_found,
  count(*) FILTER(WHERE r.status='succeeded') AS successful_fallback_runs,
  count(*) FILTER(WHERE r.status='failed') AS failed_fallback_runs,
  count(*) FILTER(WHERE r.status='succeeded' AND r.claims=0) AS successful_runs_without_claims,
  round((percentile_cont(.5) WITHIN GROUP(ORDER BY r.seconds)
    FILTER(WHERE r.status='succeeded' AND r.seconds>=0))::numeric,3) AS median_successful_run_seconds,
  round(max(r.seconds) FILTER(WHERE r.status='succeeded' AND r.seconds>=0)::numeric,3) AS max_successful_run_seconds,
  coalesce(sum(r.claims),0) AS total_claimed_jobs,
  coalesce(sum(r.verified),0) AS independently_verified_deliverables,
  coalesce(max(r.verified),0) AS observed_peak_verified_deliverables_per_run,
  coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.category) FROM per_category c),'[]'::jsonb) AS per_category,
  (SELECT s.settled_microusd FROM sal_ops.spend_limits s JOIN workspace w ON w.id=s.workspace_id) AS workspace_lifetime_settled_microusd
FROM parameters p LEFT JOIN per_run r ON true
GROUP BY p.workspace_slug,p.observed_until,p.lookback;
