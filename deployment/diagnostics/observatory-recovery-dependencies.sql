-- AI Work Observatory: terminal recovery and dependency evidence audit.
-- Authorized read-only diagnostic. Returns aggregate counts only.
-- Set as_of to UTC cutoff for event metrics; current task edge state is a separate snapshot.
WITH config AS (
  SELECT 'swapnil-ai-labs'::text AS slug,statement_timestamp() AS as_of,
    interval '7 days' AS lookback,interval '24 hours' AS recovery_slo
), workspace AS (
  SELECT w.id FROM sal_ops.workspaces w JOIN config c ON c.slug=w.slug
), terminal AS (
  SELECT DISTINCT ON (j.workspace_id,j.id)
    j.workspace_id,j.id AS failed_job,j.category,j.delivery_tool,j.evidence,
    e.id AS failure_event,e.recorded_at AS failed_at
  FROM workspace w JOIN sal_ops.jobs j ON j.workspace_id=w.id
  JOIN sal_ops.job_events e ON (e.workspace_id,e.job_id)=(j.workspace_id,j.id)
  CROSS JOIN config c
  WHERE j.delivery_tool IS NOT NULL AND (j.approved_by IS NOT NULL OR j.service_policy_id IS NOT NULL)
    AND e.recorded_at BETWEEN c.as_of-c.lookback AND c.as_of
    AND e.detail->>'reason' IN ('lease_expired','adapter_failed','database_fallback_source_unavailable')
    AND (e.event='evidence_attempt_failure' OR (e.event='service_recovery' AND e.detail->>'state'='failed'))
    AND EXISTS (
      SELECT FROM sal_ops.job_events f WHERE (f.workspace_id,f.job_id)=(j.workspace_id,j.id)
        AND f.event='failed' AND f.id<e.id AND f.recorded_at<=e.recorded_at
        AND f.detail->>'attempt'=e.detail->>'attempt'
    )
  ORDER BY j.workspace_id,j.id,e.id DESC
), linked AS (
  SELECT f.workspace_id,f.failed_job,f.failed_at,d.task_id AS diagnosis_task,
    j.id AS verified_job,v.verified_at
  FROM terminal f
  LEFT JOIN sal_ops.company_task_checkpoints d ON (d.workspace_id,d.source_job_id,d.source_event_id)=
    (f.workspace_id,f.failed_job,f.failure_event) AND d.stage='failure_diagnosis'
    AND d.task_id='ceo-recovery-'||f.failed_job::text AND d.recorded_at>=f.failed_at
    AND d.recorded_at<=(SELECT as_of FROM config)
  LEFT JOIN sal_ops.company_task_dependencies edge ON (edge.workspace_id,edge.prerequisite_task_id)=
    (d.workspace_id,d.task_id) AND edge.task_id='ceo-verify-recovery-'||f.failed_job::text
  LEFT JOIN sal_ops.company_task_checkpoints validation
    ON (validation.workspace_id,validation.task_id)=(edge.workspace_id,edge.task_id)
    AND validation.stage='recovery_validation' AND validation.recorded_at>=d.recorded_at
  LEFT JOIN sal_ops.jobs j ON (j.workspace_id,j.id)=(validation.workspace_id,validation.source_job_id)
    AND j.id<>f.failed_job AND j.category=f.category AND j.delivery_tool=f.delivery_tool
    AND j.evidence=f.evidence AND (j.approved_by IS NOT NULL OR j.service_policy_id IS NOT NULL)
  LEFT JOIN sal_ops.agent_deliverables a ON (a.workspace_id,a.job_id,a.category,a.tool)=
    (j.workspace_id,j.id,j.category,j.delivery_tool)
    AND a.commit_lease IS NOT NULL AND a.stored_at>f.failed_at AND a.body->'recorded_evidence'=j.evidence
  LEFT JOIN sal_ops.job_events done ON (done.workspace_id,done.job_id,done.id)=
    (j.workspace_id,j.id,validation.source_event_id)
    AND done.event='succeeded' AND done.id>f.failure_event AND done.recorded_at>=a.stored_at
  CROSS JOIN config c
  LEFT JOIN sal_ops.verified_scheduled_evidence v ON (v.workspace_id,v.job_id,v.category)=
    (done.workspace_id,done.job_id,j.category) AND v.verified_at>=done.recorded_at
    AND v.verified_at<=validation.recorded_at AND validation.recorded_at<=c.as_of
), recoveries AS (
  SELECT l.*,count(*) FILTER (WHERE verified_at IS NOT NULL) OVER (PARTITION BY workspace_id,verified_job) AS receipt_reuse
  FROM linked l
), recovery_counts AS (
  SELECT count(*) AS terminal_failure_jobs,
    count(*) FILTER (WHERE diagnosis_task IS NOT NULL) AS linked_diagnoses,
    count(*) FILTER (WHERE failed_at<=c.as_of-c.recovery_slo) AS matured_failure_jobs,
    count(*) FILTER (WHERE verified_at IS NOT NULL AND receipt_reuse=1) AS verified_recovery_jobs,
    count(*) FILTER (WHERE verified_at IS NOT NULL AND receipt_reuse>1) AS excluded_shared_receipt_links,
    count(*) FILTER (WHERE failed_at<=c.as_of-c.recovery_slo
      AND receipt_reuse=1 AND verified_at<=failed_at+c.recovery_slo) AS matured_verified_within_24h
  FROM recoveries CROSS JOIN config c
), edge_snapshot AS (
  SELECT count(*) AS recorded_edges,
    count(*) FILTER (WHERE child.task_id IS NULL OR prior.task_id IS NULL) AS missing_task_links,
    count(*) FILTER (WHERE child.task_id IS NOT NULL AND prior.status='completed') AS prerequisites_marked_completed,
    count(*) FILTER (WHERE child.task_id IS NOT NULL AND prior.task_id IS NOT NULL
      AND prior.status IS DISTINCT FROM 'completed') AS prerequisites_not_marked_completed
  FROM workspace w JOIN sal_ops.company_task_dependencies d ON d.workspace_id=w.id
  LEFT JOIN sal_ops.tasks child ON (child.workspace_id,child.task_id)=(d.workspace_id,d.task_id)
  LEFT JOIN sal_ops.tasks prior ON (prior.workspace_id,prior.task_id)=(d.workspace_id,d.prerequisite_task_id)
), child_candidates AS (
  SELECT j.workspace_id,j.id,j.parent_id,min(e.recorded_at) FILTER(WHERE e.event='running') AS first_start
  FROM workspace w JOIN sal_ops.jobs j ON j.workspace_id=w.id
  CROSS JOIN config c
  LEFT JOIN sal_ops.job_events e ON (e.workspace_id,e.job_id)=(j.workspace_id,j.id)
    AND e.event='running' AND e.recorded_at<=c.as_of
  WHERE j.parent_id IS NOT NULL AND j.created_at<=c.as_of
    AND (j.approved_by IS NOT NULL OR j.service_policy_id IS NOT NULL)
  GROUP BY j.workspace_id,j.id,j.parent_id
), child_outcomes AS (
  SELECT j.*,
    EXISTS (
      SELECT FROM sal_ops.jobs p
      JOIN sal_ops.agent_deliverables a ON (a.workspace_id,a.job_id,a.category,a.tool)=(p.workspace_id,p.id,p.category,p.delivery_tool)
      JOIN sal_ops.job_events s ON (s.workspace_id,s.job_id)=(p.workspace_id,p.id) AND s.event='succeeded'
      WHERE (p.workspace_id,p.id)=(j.workspace_id,j.parent_id)
        AND (p.approved_by IS NOT NULL OR p.service_policy_id IS NOT NULL)
        AND a.commit_lease IS NOT NULL AND a.body->'recorded_evidence'=p.evidence
        AND a.stored_at<=s.recorded_at AND s.recorded_at<j.first_start
    ) AS upstream_delivery_observed_before_start
  FROM child_candidates j CROSS JOIN config c
  WHERE j.first_start>=c.as_of-c.lookback
), child_counts AS (
  SELECT (SELECT count(*) FROM child_candidates) AS authorized_child_jobs_known,
    count(*) AS observed_child_starts,
    count(*) FILTER(WHERE upstream_delivery_observed_before_start) AS observed_upstream_first,
    count(*) FILTER(WHERE NOT upstream_delivery_observed_before_start) AS missing_ordering_evidence
  FROM child_outcomes
)
SELECT c.as_of AS event_cutoff,c.as_of-c.lookback AS event_window_start,
  statement_timestamp() AS dependency_graph_read_at,
  EXISTS(SELECT 1 FROM workspace) AS workspace_found,
  CASE WHEN NOT EXISTS(SELECT 1 FROM workspace) THEN 'workspace_not_found'
       WHEN r.terminal_failure_jobs=0 THEN 'no_matched_terminal_failures'
       WHEN r.matured_failure_jobs=0 THEN 'recovery_window_not_mature'
       ELSE 'matured_terminal_failures_observed' END AS recovery_coverage,
  to_jsonb(r)||jsonb_build_object('verified_recovery_rate_24h',
    round(r.matured_verified_within_24h::numeric/nullif(r.matured_failure_jobs,0),4)) AS recovery,
  to_jsonb(e) AS current_task_dependency_snapshot,
  CASE WHEN NOT EXISTS(SELECT 1 FROM workspace) THEN 'workspace_not_found'
       WHEN j.observed_child_starts=0 THEN 'no_matching_child_start_events'
       ELSE 'authorized_child_starts_observed' END AS job_dependency_coverage,
  to_jsonb(j)||jsonb_build_object('upstream_first_observed_rate',
    round(j.observed_upstream_first::numeric/nullif(j.observed_child_starts,0),4)) AS job_dependency_ordering
FROM config c CROSS JOIN recovery_counts r CROSS JOIN edge_snapshot e CROSS JOIN child_counts j;
