-- Narrow the existing scoped RPC. No new grants, admissions or receipt paths.
BEGIN;
CREATE FUNCTION sal_ops.one_time_crossref_authority(j sal_ops.jobs)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT j.category='research' AND j.delivery_tool='crossref_doi'
 AND j.requested_by IS NOT NULL AND j.service_policy_id IS NULL
 AND EXISTS (SELECT FROM sal_ops.members m WHERE m.workspace_id=j.workspace_id
   AND m.user_id=j.approved_by AND m.role='founder')
 AND NOT EXISTS (SELECT FROM sal_ops.job_events e WHERE e.workspace_id=j.workspace_id
   AND e.job_id=j.id AND e.event='recurring_approval')
$$;
REVOKE ALL ON FUNCTION sal_ops.one_time_crossref_authority(sal_ops.jobs)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

-- Preserve 083's lock, budget, lease, retry and Docs checks. Restrict both
-- expired-lease recovery and candidate selection for the Crossref RPC.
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
  UPDATE sal_ops.jobs AS expired_job SET state=CASE WHEN attempts>=3 THEN 'failed' ELSE 'queued' END,
   lease_id=NULL,lease_until=NULL,available_at=clock_timestamp()+make_interval(secs=>power(2,attempts)::int),updated_at=clock_timestamp()
   WHERE workspace_id=w AND state='running' AND delivery_tool IS NOT NULL
   AND (p_tool IS DISTINCT FROM 'crossref_doi' OR sal_ops.one_time_crossref_authority(expired_job))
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
 WHERE q.workspace_id=w AND q.delivery_tool IS NOT NULL AND (p_tool IS NULL OR q.delivery_tool=p_tool) AND (p_tool IS DISTINCT FROM 'crossref_doi' OR sal_ops.one_time_crossref_authority(q))
 AND CASE WHEN q.delivery_tool='developer_docs_manifest'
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
COMMIT;
