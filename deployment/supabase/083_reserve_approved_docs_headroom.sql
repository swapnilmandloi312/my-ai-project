BEGIN;

-- Preserve one shared slot per ready approved hosted route while founder staging
-- is enabled. At most two slots are reserved; the caller meters every lease.
CREATE OR REPLACE FUNCTION sal_ops.database_evidence_dispatch_headroom(p_workspace uuid, p_at timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE lim sal_ops.job_limits%ROWTYPE; env sal_ops.activation_envelopes%ROWTYPE;
 cap sal_ops.service_rolling_budgets%ROWTYPE; policy sal_ops.service_renewal_policies%ROWTYPE;
 slots int; h int; d int; wk int;
BEGIN
 IF p_workspace IS NULL OR p_at IS NULL OR NOT sal_ops.service_budget_available(p_workspace)
 THEN RETURN 0; END IF;
 SELECT * INTO lim FROM sal_ops.job_limits WHERE workspace_id=p_workspace;
 IF NOT FOUND OR lim.stopped THEN RETURN 0; END IF;
 SELECT * INTO env FROM sal_ops.activation_envelopes WHERE workspace_id=p_workspace;
 IF NOT FOUND OR env.revoked_at IS NOT NULL OR env.expires_at<=p_at
 OR NOT EXISTS (SELECT FROM sal_ops.spend_limits WHERE workspace_id=p_workspace
    AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
 THEN RETURN 0; END IF;
 slots:=least(4,lim.attempt_limit-lim.attempts_used,env.max_total_attempts-lim.attempts_used);
 IF slots<=0 THEN RETURN 0; END IF;
 SELECT * INTO cap FROM sal_ops.service_rolling_budgets WHERE workspace_id=p_workspace;
 -- Preserve compatible finite-envelope canaries without rolling policy.
 IF NOT FOUND THEN RETURN slots; END IF;
 SELECT * INTO policy FROM sal_ops.service_renewal_policies WHERE workspace_id=p_workspace;
 SELECT count(*) FILTER (WHERE claimed_at>p_at-interval '1 hour'),
   count(*) FILTER (WHERE claimed_at>p_at-interval '24 hours'),count(*)
 INTO h,d,wk FROM sal_ops.service_rolling_attempts
 WHERE workspace_id=p_workspace AND claimed_at>p_at-interval '7 days';
 slots:=least(slots,cap.hourly_limit-h,cap.daily_limit-d);
 IF policy.workspace_id IS NOT NULL THEN
  slots:=least(slots,policy.weekly_limit-wk);
  IF EXISTS (
   SELECT FROM sal_ops.ceo_staging_policies s JOIN sal_ops.members m USING(workspace_id)
   WHERE s.workspace_id=p_workspace AND m.user_id=s.enabled_by AND m.role='founder'
  )
  AND EXISTS (
   SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_controls a USING(workspace_id,category)
   WHERE j.workspace_id=p_workspace AND j.delivery_tool='workspace_operations'
    AND j.state='queued' AND j.approved_by IS NOT NULL AND NOT a.paused
    AND j.available_at<=p_at AND j.attempts<3 AND sal_ops.evidence_policy_current(p_workspace,j.id)
    AND (j.parent_id IS NULL OR EXISTS (SELECT FROM sal_ops.jobs p
     WHERE p.workspace_id=p_workspace AND p.id=j.parent_id AND p.state='succeeded'))
  ) THEN slots:=slots-1; END IF;
  -- The hosted Operations batch also offers one bounded Developer Docs claim.
  -- Reserve a second lane only for a current, founder-approved, ready Docs job.
  -- Do not reserve for recurring copies, malformed evidence or paused work.
  IF EXISTS (
   SELECT FROM sal_ops.ceo_staging_policies s JOIN sal_ops.members m USING(workspace_id)
   WHERE s.workspace_id=p_workspace AND m.user_id=s.enabled_by AND m.role='founder'
  )
  AND EXISTS (
   SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_controls a USING(workspace_id,category)
   JOIN sal_ops.members m ON m.workspace_id=j.workspace_id AND m.user_id=j.approved_by AND m.role='founder'
   WHERE j.workspace_id=p_workspace AND j.delivery_tool='developer_docs_manifest'
    AND j.state='queued' AND j.approved_by IS NOT NULL AND j.service_policy_id IS NULL AND NOT a.paused
    AND j.available_at<=p_at AND j.attempts<3 AND sal_ops.evidence_policy_current(p_workspace,j.id)
    AND sal_ops.is_developer_docs_request(j.category,j.delivery_tool,j.evidence)
    AND (j.parent_id IS NULL OR EXISTS (SELECT FROM sal_ops.jobs p
     WHERE p.workspace_id=p_workspace AND p.id=j.parent_id AND p.state='succeeded'))
  ) THEN slots:=slots-1; END IF;
 END IF;
 RETURN greatest(0,slots);
END $function$;

COMMIT;
