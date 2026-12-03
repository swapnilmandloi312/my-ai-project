-- AI Work Observatory: audit-safe outcome telemetry for the database scheduler.
-- Run as an authorized database reader. Returns aggregates only; no payloads or identities.
-- Half-open, consecutive 24-hour cohorts by scheduler start. Both cohorts mature for 15 minutes.
-- Set as_of to a fixed UTC timestamp to reproduce results while scheduler history is retained.
WITH settings AS (
  SELECT statement_timestamp() AS as_of,'swapnil-ai-labs'::text AS workspace_slug,
    interval '24 hours' AS cohort_width,interval '15 minutes' AS receipt_slo
), workspace AS (
  SELECT w.id FROM sal_ops.workspaces w JOIN settings s ON s.workspace_slug=w.slug
), windows AS (
  SELECT i AS offset_days,s.as_of-s.receipt_slo-(i+1)*s.cohort_width AS start_at,
    s.as_of-s.receipt_slo-i*s.cohort_width AS end_at,s.receipt_slo,s.as_of
  FROM settings s CROSS JOIN generate_series(0,1) AS i
), cron_runs AS (
  SELECT w.offset_days,w.receipt_slo,w.as_of,r.runid,r.status,r.start_time,r.end_time
  FROM windows w JOIN cron.job_run_details r ON r.start_time>=w.start_at AND r.start_time<w.end_at
  JOIN cron.job c ON c.jobid=r.jobid AND c.jobname='swapnil-ai-labs-database-evidence-fallback'
  WHERE EXISTS (SELECT 1 FROM workspace)
), claims AS (
  SELECT r.offset_days,r.runid,r.status AS scheduler_status,r.start_time,r.end_time,
    r.receipt_slo,r.as_of,j.workspace_id,j.id AS job_id,j.category,
    min(e.recorded_at) AS claimed_at
  FROM cron_runs r JOIN sal_ops.job_events e
    ON e.event='database_scheduled_claim' AND e.detail->>'run_id'=r.runid::text
    AND e.recorded_at>=r.start_time AND (r.end_time IS NULL OR e.recorded_at<=r.end_time)
  JOIN workspace w ON w.id=e.workspace_id
  JOIN sal_ops.jobs j ON (j.workspace_id,j.id)=(e.workspace_id,e.job_id)
  WHERE j.service_policy_id IS NOT NULL
  GROUP BY r.offset_days,r.runid,r.status,r.start_time,r.end_time,r.receipt_slo,r.as_of,j.workspace_id,j.id,j.category
), evidence AS (
  SELECT c.*,d.stored_at,v.verified_at,
    EXISTS (
      SELECT FROM sal_ops.job_events e
      WHERE (e.workspace_id,e.job_id)=(c.workspace_id,c.job_id)
        AND e.event='evidence_attempt_failure' AND e.recorded_at>=c.claimed_at
        AND e.recorded_at<=least(c.end_time,c.as_of)
    ) AS has_failure_event
  FROM claims c
  LEFT JOIN sal_ops.agent_deliverables d
    ON (d.workspace_id,d.job_id,d.category)=(c.workspace_id,c.job_id,c.category)
    AND c.scheduler_status='succeeded' AND d.stored_at BETWEEN c.claimed_at AND c.end_time
    AND d.commit_lease IS NOT NULL AND EXISTS (
      SELECT FROM sal_ops.job_events e
      WHERE (e.workspace_id,e.job_id)=(c.workspace_id,c.job_id)
        AND e.event='database_scheduled_claim' AND e.detail->>'run_id'=c.runid::text
        AND e.detail->>'lease'=d.commit_lease::text AND e.recorded_at BETWEEN c.claimed_at AND d.stored_at
    )
  LEFT JOIN sal_ops.verified_scheduled_evidence v
    ON (v.workspace_id,v.job_id,v.category)=(c.workspace_id,c.job_id,c.category)
    AND v.provenance='database_schedule' AND v.run_id='9'||lpad(c.runid::text,18,'0')||':1'
    AND v.verified_at BETWEEN d.stored_at AND c.as_of
), observations AS (
  SELECT offset_days,category,
    CASE WHEN verified_at IS NOT NULL THEN 'independently_verified'
         WHEN stored_at IS NOT NULL THEN 'leased_delivery_unverified'
         WHEN has_failure_event THEN 'recorded_source_failure'
         ELSE 'unresolved_without_matching_delivery' END AS outcome,
    verified_at<=start_time+receipt_slo AS within_receipt_slo,
    extract(epoch FROM stored_at-claimed_at) AS delivery_seconds,
    extract(epoch FROM verified_at-stored_at) AS verification_seconds
  FROM evidence
), aggregates AS (
  SELECT offset_days,grouping(category) AS workspace_level,category,count(*) AS claims,
    count(*) FILTER (WHERE outcome='independently_verified') AS verified,
    count(*) FILTER (WHERE within_receipt_slo) AS verified_within_15m,
    count(*) FILTER (WHERE outcome='leased_delivery_unverified') AS unverified_deliveries,
    count(*) FILTER (WHERE outcome='recorded_source_failure') AS recorded_source_failures,
    count(*) FILTER (WHERE outcome='unresolved_without_matching_delivery') AS unresolved,
    round((percentile_cont(.95) WITHIN GROUP (ORDER BY delivery_seconds))::numeric,3) AS p95_delivery_seconds,
    round((percentile_cont(.95) WITHIN GROUP (ORDER BY verification_seconds))::numeric,3) AS p95_verification_seconds
  FROM observations GROUP BY GROUPING SETS ((offset_days,category),(offset_days))
)
SELECT w.offset_days AS baseline_offset_days,w.start_at,w.end_at,w.as_of,
  EXISTS (SELECT 1 FROM workspace) AS workspace_found,
  (SELECT count(*) FROM cron_runs r WHERE r.offset_days=w.offset_days) AS scheduler_runs,
  coalesce(a.claims,0) AS claims,coalesce(a.verified,0) AS verified,
  coalesce(a.verified_within_15m,0) AS verified_within_15m,
  coalesce(a.unverified_deliveries,0) AS unverified_deliveries,
  coalesce(a.recorded_source_failures,0) AS recorded_source_failures,
  coalesce(a.unresolved,0) AS unresolved,
  round(a.verified_within_15m::numeric/nullif(a.claims,0),4) AS verification_rate_15m,
  a.p95_delivery_seconds,a.p95_verification_seconds,
  coalesce((SELECT jsonb_agg(to_jsonb(c)-'offset_days'-'workspace_level' ORDER BY c.category)
    FROM aggregates c WHERE c.offset_days=w.offset_days AND c.workspace_level=0),'[]'::jsonb) AS by_agent
FROM windows w LEFT JOIN aggregates a ON a.offset_days=w.offset_days AND a.workspace_level=1
ORDER BY w.offset_days;
