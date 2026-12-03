-- AI Work Observatory: evidence-gated per-agent database scheduler reliability index, v1.
-- Run as authorized read-only SQL. No identities, payloads or receipt identifiers are returned.
-- Fixed seven-day cohort with 15 minutes maturity. Pin as_of and retain evidence for reproduction.
-- Provenance predicates match observatory-scheduled-outcomes.sql (the narrower 24h cohort report).
WITH settings AS (
  SELECT statement_timestamp() AS as_of,'swapnil-ai-labs'::text AS workspace_slug,
    interval '7 days' AS cohort_width,interval '15 minutes' AS receipt_slo
), workspace AS (
  SELECT w.id FROM sal_ops.workspaces w JOIN settings s ON s.workspace_slug=w.slug
), windows AS (
  SELECT i AS offset_days,s.as_of-s.receipt_slo-(i+1)*s.cohort_width AS start_at,
    s.as_of-s.receipt_slo-i*s.cohort_width AS end_at,s.receipt_slo,s.as_of
  FROM settings s CROSS JOIN generate_series(0,0) AS i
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

), measurements AS (
  SELECT category,
    count(*) AS claims,
    count(stored_at) AS matched_deliveries,
    count(verified_at) AS receipts,
    count(*) FILTER (WHERE verified_at<=start_time+receipt_slo) AS timely_receipts,
    count(*) FILTER (WHERE stored_at IS NULL AND has_failure_event) AS recorded_source_failures,
    percentile_cont(ARRAY[.5,.95,.99]::double precision[])
      WITHIN GROUP (ORDER BY extract(epoch FROM stored_at-claimed_at)) AS delivery_quantiles,
    percentile_cont(ARRAY[.5,.95,.99]::double precision[])
      WITHIN GROUP (ORDER BY extract(epoch FROM verified_at-claimed_at)) AS end_to_end_quantiles
  FROM evidence GROUP BY category
), profiles AS (
  SELECT p.category
  FROM sal_ops.agent_profiles p
  WHERE EXISTS (SELECT 1 FROM workspace)
), series AS (
  SELECT p.category,coalesce(m.claims,0) AS claims,coalesce(m.matched_deliveries,0) AS matched_deliveries,
    coalesce(m.receipts,0) AS receipts,coalesce(m.timely_receipts,0) AS timely_receipts,
    coalesce(m.recorded_source_failures,0) AS recorded_source_failures,
    m.delivery_quantiles,m.end_to_end_quantiles,
    m.timely_receipts::numeric/nullif(m.claims,0) AS timely_rate
  FROM profiles p LEFT JOIN measurements m USING(category)
), support AS (
  SELECT (SELECT count(*) FROM cron_runs) AS scheduler_runs, EXISTS (SELECT 1 FROM workspace) AS workspace_found
), agent_scores AS (
  SELECT a.category,a.claims,a.matched_deliveries,a.receipts,a.timely_receipts,a.recorded_source_failures,
    CASE WHEN s.scheduler_runs=0 THEN 'no_scheduler_runs_observed'
         WHEN a.claims=0 THEN 'no_matching_claims'
         WHEN a.receipts=0 THEN 'claimed_no_verified_receipts'
         ELSE 'verified_receipts_observed' END AS observation_status,
    round(a.timely_rate,4) AS timely_verification_rate,
    CASE WHEN a.claims=0 THEN 'no_denominator'
         WHEN a.claims<20 THEN 'sparse_claims'
         ELSE 'claim_threshold_met' END AS reliability_index_support,
    -- 95% Wilson lower bound, scaled 0–100. Independent scheduling receipts are
    -- required to score success. This is a conservative descriptive index, not
    -- a calibrated confidence guarantee for time-correlated production claims.
    CASE WHEN a.claims>=20 THEN round(100*greatest(0::numeric,least(1::numeric,
      (a.timely_rate+3.8416/(2*a.claims)-1.96*sqrt(a.timely_rate*(1-a.timely_rate)/a.claims+
      3.8416/(4*a.claims::numeric*a.claims)))/(1+3.8416/a.claims))),2) END AS reliability_index_v1,
    jsonb_build_object(
      'delivery',jsonb_build_object(
        'samples',a.matched_deliveries,
        'p50_seconds',CASE WHEN a.matched_deliveries>=5 THEN round(a.delivery_quantiles[1]::numeric,3) END,
        'p95_seconds',CASE WHEN a.matched_deliveries>=20 THEN round(a.delivery_quantiles[2]::numeric,3) END,
        'p99_seconds',CASE WHEN a.matched_deliveries>=100 THEN round(a.delivery_quantiles[3]::numeric,3) END),
      'claimed_to_verified',jsonb_build_object(
        'samples',a.receipts,
        'p50_seconds',CASE WHEN a.receipts>=5 THEN round(a.end_to_end_quantiles[1]::numeric,3) END,
        'p95_seconds',CASE WHEN a.receipts>=20 THEN round(a.end_to_end_quantiles[2]::numeric,3) END,
        'p99_seconds',CASE WHEN a.receipts>=100 THEN round(a.end_to_end_quantiles[3]::numeric,3) END)
    ) AS latency
  FROM series a CROSS JOIN support s
)
SELECT w.as_of,w.start_at,w.end_at,s.workspace_found,
  CASE WHEN NOT s.workspace_found THEN 'workspace_not_found'
       WHEN s.scheduler_runs=0 THEN 'no_scheduler_runs_observed' ELSE 'scheduler_history_observed' END AS coverage,
  s.scheduler_runs,'db_fallback_wilson_15m_v1' AS index_method,
  jsonb_build_object('reliability_min_claims',20,'p50_min_samples',5,'p95_min_samples',20,'p99_min_samples',100) AS cutoffs,
  (SELECT count(*) FROM agent_scores WHERE reliability_index_v1 IS NOT NULL) AS agents_with_index,
  coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY category) FROM agent_scores a),'[]'::jsonb) AS agents
FROM windows w CROSS JOIN support s;
