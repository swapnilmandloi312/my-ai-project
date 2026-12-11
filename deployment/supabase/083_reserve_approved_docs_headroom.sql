BEGIN;

-- The hosted Docs adapter consumes a founder-approved one-time template.
-- Service-authorized copies use the separate scheduled database executor.
CREATE FUNCTION sal_ops.approved_docs_claimable(q sal_ops.jobs, p_at timestamptz)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT q.state='queued' AND q.service_policy_id IS NULL AND q.attempts<3
  AND q.available_at<=p_at AND sal_ops.is_developer_docs_request(q.category,q.delivery_tool,q.evidence)
  AND EXISTS (SELECT FROM sal_ops.members m WHERE m.workspace_id=q.workspace_id
    AND m.user_id=q.approved_by AND m.role='founder')
  AND EXISTS (SELECT FROM sal_ops.agent_controls a WHERE a.workspace_id=q.workspace_id
    AND a.category=q.category AND NOT a.paused)
  AND (q.parent_id IS NULL OR EXISTS (SELECT FROM sal_ops.jobs parent
    WHERE parent.workspace_id=q.workspace_id AND parent.id=q.parent_id AND parent.state='succeeded'))
  AND sal_ops.evidence_policy_current(q.workspace_id,q.id)
$$;
REVOKE ALL ON FUNCTION sal_ops.approved_docs_claimable(sal_ops.jobs,timestamptz)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

-- Preserve the 077 broker and metering. The Docs selector and capacity
-- reservation consult the same row predicate, including the generic claim path.
CREATE OR REPLACE FUNCTION sal_ops.claim_evidence_job_for_tool(p_tool text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $function$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; j sal_ops.jobs%ROWTYPE; budget_ready boolean;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF lim.stopped THEN RETURN NULL; END IF;
 UPDATE sal_ops.jobs q
 SET state='cancelled',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp()
 WHERE q.workspace_id=w AND q.state IN ('queued','running') AND q.delivery_tool='git_revision'
 AND (p_tool IS NULL OR p_tool=q.delivery_tool) AND (NOT sal_ops.evidence_policy_current(w,q.id) OR
      (q.service_policy_id IS NOT NULL AND NOT sal_ops.service_evidence_current(w,q.service_policy_id)));
 WITH expired AS (
  UPDATE sal_ops.jobs SET state=CASE WHEN attempts>=3 THEN 'failed' ELSE 'queued' END,
   lease_id=NULL,lease_until=NULL,available_at=clock_timestamp()+make_interval(secs=>power(2,attempts)::int),updated_at=clock_timestamp()
   WHERE workspace_id=w AND state='running' AND delivery_tool IS NOT NULL
   AND (p_tool IS NULL OR delivery_tool=p_tool) AND lease_until<=clock_timestamp()
   RETURNING workspace_id,id,attempts,state,available_at
 )
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 SELECT workspace_id,id,'evidence_attempt_failure',
  jsonb_build_object('reason','lease_expired','attempt',attempts,'state',state,
   'retry_at',CASE WHEN state='queued' THEN available_at END)
 FROM expired;
 IF lim.attempts_used>=lim.attempt_limit THEN RETURN NULL; END IF;
 budget_ready:=sal_ops.service_budget_available(w);
 IF EXISTS (SELECT FROM sal_ops.service_renewal_policies WHERE workspace_id=w)
 AND (NOT budget_ready OR NOT EXISTS (SELECT FROM sal_ops.activation_envelopes
   WHERE workspace_id=w AND max_total_attempts>lim.attempts_used)) THEN RETURN NULL; END IF;
 IF p_tool='git_revision' AND budget_ready THEN PERFORM sal_ops.materialize_service_evidence(w); END IF;
 SELECT q.* INTO j FROM sal_ops.jobs q JOIN sal_ops.agent_controls a ON a.workspace_id=q.workspace_id AND a.category=q.category
 WHERE q.workspace_id=w AND q.delivery_tool IS NOT NULL AND (p_tool IS NULL OR q.delivery_tool=p_tool) AND CASE WHEN q.delivery_tool='developer_docs_manifest'
 THEN sal_ops.approved_docs_claimable(q,clock_timestamp())
 ELSE q.state='queued' AND (q.approved_by IS NOT NULL OR (budget_ready AND sal_ops.service_evidence_current(w,q.service_policy_id))) AND NOT a.paused
 AND sal_ops.evidence_policy_current(w,q.id)
 AND q.available_at<=clock_timestamp() AND q.attempts<3 END ORDER BY q.created_at,q.id LIMIT 1 FOR UPDATE OF q SKIP LOCKED;
 IF NOT FOUND THEN RETURN NULL; END IF;
 UPDATE sal_ops.job_limits SET attempts_used=attempts_used+1 WHERE workspace_id=w;
 UPDATE sal_ops.jobs SET state='running',attempts=attempts+1,lease_id=gen_random_uuid(),lease_until=clock_timestamp()+interval '60 seconds',updated_at=clock_timestamp()
 WHERE id=j.id RETURNING * INTO j;
 RETURN jsonb_build_object('id',j.id,'lease_id',j.lease_id,'category',j.category,'evidence',j.evidence,'tool',j.delivery_tool);
END
$function$;

-- One nonrenewable handoff per bound worker run and workspace. The marker
-- confers neither authority to execute nor a scheduled execution receipt.
CREATE UNIQUE INDEX job_events_hosted_docs_opportunity_idx ON sal_ops.job_events
 (workspace_id,(detail->>'run')) WHERE event='hosted_docs_opportunity';

CREATE OR REPLACE FUNCTION sal_ops.claim_hosted_operations_evidence(p_run text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE job jsonb; w uuid; stamp timestamptz;
BEGIN
 IF p_run IS NULL OR p_run !~ '^[0-9]{1,20}:[0-9]{1,6}$'
 THEN RAISE EXCEPTION 'invalid hosted invocation' USING ERRCODE='22023'; END IF;
 job:=sal_ops.claim_operations_evidence_job();
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 IF job IS NOT NULL THEN
  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  SELECT j.workspace_id,j.id,'hosted_operations_claim',
   jsonb_build_object('run',p_run,'lease',j.lease_id,'attempt',j.attempts)
  FROM sal_ops.jobs j WHERE j.workspace_id=w AND j.id=(job->>'id')::uuid
   AND j.lease_id=(job->>'lease_id')::uuid;
 END IF;
 stamp:=clock_timestamp();
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail,recorded_at)
 SELECT w,q.id,'hosted_docs_opportunity',jsonb_build_object('run',p_run),stamp
 FROM sal_ops.jobs q WHERE q.workspace_id=w AND q.delivery_tool='developer_docs_manifest'
 AND sal_ops.approved_docs_claimable(q,stamp)
 AND EXISTS (SELECT FROM sal_ops.ceo_staging_policies s JOIN sal_ops.members m
   ON (m.workspace_id,m.user_id)=(s.workspace_id,s.enabled_by)
   WHERE s.workspace_id=w AND m.role='founder')
 ORDER BY q.created_at,q.id LIMIT 1 ON CONFLICT DO NOTHING;
 RETURN job;
END $$;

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
  -- Only an actual worker invocation can open the short handoff window.
  IF EXISTS (
   SELECT FROM sal_ops.job_events e JOIN sal_ops.jobs q
    ON (q.workspace_id,q.id)=(e.workspace_id,e.job_id)
   WHERE e.workspace_id=p_workspace AND e.event='hosted_docs_opportunity'
    AND e.recorded_at<=p_at AND e.recorded_at>p_at-interval '60 seconds'
    AND sal_ops.approved_docs_claimable(q,p_at)
    AND EXISTS (SELECT FROM sal_ops.ceo_staging_policies s JOIN sal_ops.members m
      ON (m.workspace_id,m.user_id)=(s.workspace_id,s.enabled_by)
      WHERE s.workspace_id=p_workspace AND m.role='founder')
    AND EXISTS (SELECT FROM sal_ops.worker_bindings b WHERE b.workspace_id=p_workspace
      AND b.role_name='sal_hourly_worker' AND b.enabled)
  ) THEN slots:=slots-1; END IF;
 END IF;
 RETURN greatest(0,slots);
END $function$;

COMMIT;
