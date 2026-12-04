-- Read-only release preflight for the existing production scheduler.
-- Run as an authorized operations reader. No contact data or evidence payloads
-- are returned. Scheduled receipts are necessary, not proof of hourly cadence;
-- use production-cadence.sql to measure cadence over a chosen time window.
WITH workspace AS (
  SELECT id FROM sal_ops.workspaces WHERE slug='swapnil-ai-labs'
), guard AS (
  SELECT w.id,l.stopped,l.attempt_limit,l.attempts_used,
    e.eligible_categories AS envelope_categories,
    e.revoked_at IS NULL AND e.expires_at>now() AS envelope_current,
    r.eligible_categories AS standing_categories,
    r.revoked_at IS NULL AND r.not_before<=now() AND r.authorized_until>now() AS standing_current,
    CASE WHEN b.revoked_at IS NULL AND b.expires_at>now() THEN b.hourly_limit END AS hourly_cap,
    CASE WHEN b.revoked_at IS NULL AND b.expires_at>now() THEN b.daily_limit END AS daily_cap,
    CASE WHEN r.revoked_at IS NULL AND r.not_before<=now() AND r.authorized_until>now() THEN r.weekly_limit END AS weekly_cap,
    s.settled_microusd
  FROM workspace w
  LEFT JOIN sal_ops.job_limits l ON l.workspace_id=w.id
  LEFT JOIN sal_ops.activation_envelopes e ON e.workspace_id=w.id
  LEFT JOIN sal_ops.service_renewal_policies r ON r.workspace_id=w.id
  LEFT JOIN sal_ops.service_rolling_budgets b ON b.workspace_id=w.id
  LEFT JOIN sal_ops.spend_limits s ON s.workspace_id=w.id
), receipts AS (
  SELECT v.category,count(DISTINCT split_part(v.run_id,':',1)) AS runs,max(v.verified_at) AS latest
  FROM sal_ops.verified_scheduled_evidence v JOIN workspace w ON w.id=v.workspace_id
  GROUP BY v.category
), reviewed_templates AS (
  SELECT j.category,bool_or(sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)) AS supported
  FROM sal_ops.jobs j JOIN workspace w ON w.id=j.workspace_id
  JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category,d.tool)=(j.workspace_id,j.id,j.category,j.delivery_tool)
  WHERE j.state='succeeded' AND j.approved_by IS NOT NULL AND d.commit_lease IS NOT NULL
  GROUP BY j.category
), prior_deliveries AS (
  SELECT DISTINCT d.category FROM sal_ops.agent_deliverables d JOIN workspace w ON w.id=d.workspace_id
), current_grants AS (
  SELECT DISTINCT j.category
  FROM sal_ops.service_evidence_policies p JOIN workspace w ON w.id=p.workspace_id
  JOIN sal_ops.jobs j ON (j.workspace_id,j.id)=(p.workspace_id,p.template_id)
  WHERE p.revoked_at IS NULL AND p.expires_at>now() AND p.remaining>0
), source_blockers AS (
  SELECT DISTINCT t.category FROM sal_ops.tasks t JOIN workspace w ON w.id=t.workspace_id
  WHERE t.status='blocked' AND t.category IN ('customer_success','support_ops','marketing_analytics')
), readiness AS (
  SELECT p.category,
     d.category IS NOT NULL AS has_historical_delivery,
     coalesce(t.supported,false) AS has_reviewed_scheduled_template,
     coalesce(g.standing_current AND p.category=ANY(g.standing_categories),false) AS in_current_standing_scope,
     coalesce(g.envelope_current AND p.category=ANY(g.envelope_categories),false) AS in_current_rollout_scope,
     coalesce(NOT a.paused,false) AS unpaused,
     c.category IS NOT NULL AS has_active_grant,
     s.category IS NOT NULL AS has_source_blocker,
     coalesce(r.runs,0) AS verified_runs,
     r.latest AS latest_verified_at
  FROM sal_ops.agent_profiles p CROSS JOIN guard g
  LEFT JOIN receipts r USING(category)
  LEFT JOIN reviewed_templates t USING(category)
  LEFT JOIN prior_deliveries d USING(category)
  LEFT JOIN current_grants c USING(category)
  LEFT JOIN source_blockers s USING(category)
  LEFT JOIN sal_ops.agent_controls a ON a.workspace_id=g.id AND a.category=p.category
), totals AS (
  SELECT count(*) AS registered,count(*) FILTER(WHERE has_historical_delivery) AS historical,
      count(*) FILTER(WHERE has_reviewed_scheduled_template) AS supported,
      count(*) FILTER(WHERE in_current_standing_scope) AS standing,
      count(*) FILTER(WHERE verified_runs>=2) AS recurring
  FROM readiness
)
SELECT now() AS checked_at,totals.*,g.stopped,g.attempt_limit-g.attempts_used AS released_attempts_remaining,
  g.hourly_cap,g.daily_cap,g.weekly_cap,
  totals.registered AS minimum_hourly_attempts,
  totals.registered*24 AS minimum_daily_attempts,
  totals.registered*168 AS minimum_weekly_attempts,
  g.settled_microusd,
  (SELECT jsonb_agg(to_jsonb(r) ORDER BY category) FROM readiness r) AS category_evidence
FROM totals CROSS JOIN guard g;
