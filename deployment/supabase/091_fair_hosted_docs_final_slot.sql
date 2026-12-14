BEGIN;

-- Keep the scheduled worker RPCs and batch unchanged. With exactly one
-- hourly slot left, alternate between the already approved hosted lanes.
CREATE OR REPLACE FUNCTION sal_ops.claim_hosted_operations_evidence(p_run text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE job jsonb; w uuid; stamp timestamptz;
BEGIN
 IF p_run IS NULL OR p_run !~ '^[0-9]{1,20}:[0-9]{1,6}$'
 THEN RAISE EXCEPTION 'invalid hosted invocation' USING ERRCODE='22023'; END IF;

 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 -- Serialize the final-slot decision with the shared claim/budget broker.
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 stamp:=clock_timestamp();
 IF p_run ~ '^[1-9][0-9]{0,19}:[1-9][0-9]{0,5}$'
 AND EXISTS (SELECT FROM sal_ops.service_rolling_budgets b JOIN sal_ops.service_renewal_policies p USING(workspace_id)
   JOIN sal_ops.job_limits l USING(workspace_id) JOIN sal_ops.activation_envelopes a USING(workspace_id)
  WHERE b.workspace_id=w AND l.attempts_used<least(l.attempt_limit,a.max_total_attempts)
   AND b.hourly_limit-1=(SELECT count(*) FROM sal_ops.service_rolling_attempts
    WHERE workspace_id=w AND claimed_at>stamp-interval '1 hour'))
 AND sal_ops.service_budget_available(w)
 AND NOT EXISTS (SELECT FROM sal_ops.job_events
  WHERE workspace_id=w AND event='hosted_developer_docs_claim'
    AND split_part(detail->>'run',':',1)=split_part(p_run,':',1))
 THEN
  -- A replay may respect an active handoff, but cannot restart its clock.
  IF EXISTS (SELECT FROM sal_ops.job_events e JOIN sal_ops.jobs q
   ON (q.workspace_id,q.id)=(e.workspace_id,e.job_id)
   WHERE e.workspace_id=w AND e.event='hosted_docs_opportunity'
    AND e.detail->>'run'=p_run AND e.detail->'last_slot_yield'='true'::jsonb
    AND e.recorded_at>stamp-interval '60 seconds' AND sal_ops.approved_docs_claimable(q,stamp))
  THEN RETURN NULL; END IF;

  -- A completed handoff attempt counts as a turn even if Docs returned idle.
  -- Ordering by event ID remains deterministic when timestamps tie.
  IF (SELECT event FROM sal_ops.job_events
      WHERE workspace_id=w AND (event IN ('hosted_operations_claim','hosted_developer_docs_claim')
       OR (event='hosted_docs_opportunity' AND detail->'last_slot_yield'='true'::jsonb))
      ORDER BY id DESC LIMIT 1) IS NOT DISTINCT FROM 'hosted_operations_claim'
  THEN
   INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail,recorded_at)
   SELECT w,q.id,'hosted_docs_opportunity',jsonb_build_object('run',p_run,'last_slot_yield',true),stamp
   FROM sal_ops.jobs q WHERE q.workspace_id=w AND q.delivery_tool='developer_docs_manifest'
    AND sal_ops.approved_docs_claimable(q,stamp)
    AND EXISTS (SELECT FROM sal_ops.ceo_staging_policies s JOIN sal_ops.members m
      ON (m.workspace_id,m.user_id)=(s.workspace_id,s.enabled_by)
      WHERE s.workspace_id=w AND m.role='founder')
   ORDER BY q.created_at,q.id LIMIT 1 ON CONFLICT DO NOTHING;
   IF FOUND THEN RETURN NULL; END IF;
  END IF;
 END IF;
 job:=sal_ops.claim_operations_evidence_job();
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

COMMIT;
