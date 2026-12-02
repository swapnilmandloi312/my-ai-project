-- Preserve existing evidence lease and completion RPC contracts.
-- These private events carry fixed reasons and never record adapter inputs.
BEGIN;
CREATE FUNCTION sal_ops.evidence_policy_current(w uuid, job uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT NOT EXISTS (
  SELECT FROM sal_ops.job_events e
  WHERE e.workspace_id=w AND e.job_id=job AND e.event='recurring_approval'
  AND NOT EXISTS (
   SELECT FROM sal_ops.evidence_schedules s
   JOIN sal_ops.jobs j ON j.workspace_id=s.workspace_id AND j.id=job
   JOIN sal_ops.members m ON m.workspace_id=s.workspace_id
     AND m.user_id=s.approval_founder AND m.role='founder'
   JOIN LATERAL (
    SELECT a.id,a.event
    FROM sal_ops.job_events a
    WHERE a.workspace_id=s.workspace_id AND a.job_id=s.template_job
     AND a.event IN ('standing_authorization_granted','standing_authorization_revoked')
     AND a.detail->>'schedule_id'=s.id::text
    ORDER BY a.id DESC LIMIT 1
   ) policy ON policy.event='standing_authorization_granted' AND policy.id<e.id
   WHERE s.workspace_id=w AND s.id::text=e.detail->>'schedule_id' AND s.enabled
    AND s.approval_until>statement_timestamp()
    AND j.approved_by=s.approval_founder AND j.delivery_tool='git_revision'
  )
 )
$$;
REVOKE ALL ON FUNCTION sal_ops.evidence_policy_current(uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE OR REPLACE FUNCTION sal_ops.claim_evidence_job_for_tool(p_tool text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; j sal_ops.jobs%ROWTYPE;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF lim.stopped THEN RETURN NULL; END IF;
 UPDATE sal_ops.jobs q
 SET state='cancelled',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp()
 WHERE q.workspace_id=w AND q.state IN ('queued','running') AND q.delivery_tool='git_revision'
 AND (p_tool IS NULL OR p_tool=q.delivery_tool) AND NOT sal_ops.evidence_policy_current(w,q.id);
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
 SELECT q.* INTO j FROM sal_ops.jobs q JOIN sal_ops.agent_controls a ON a.workspace_id=q.workspace_id AND a.category=q.category
 WHERE q.workspace_id=w AND q.delivery_tool IS NOT NULL AND (p_tool IS NULL OR q.delivery_tool=p_tool) AND q.state='queued' AND q.approved_by IS NOT NULL AND NOT a.paused
 AND sal_ops.evidence_policy_current(w,q.id)
 AND q.available_at<=clock_timestamp() AND q.attempts<3 ORDER BY q.created_at,q.id LIMIT 1 FOR UPDATE OF q SKIP LOCKED;
 IF NOT FOUND THEN RETURN NULL; END IF;
 UPDATE sal_ops.job_limits SET attempts_used=attempts_used+1 WHERE workspace_id=w;
 UPDATE sal_ops.jobs SET state='running',attempts=attempts+1,lease_id=gen_random_uuid(),lease_until=clock_timestamp()+interval '60 seconds',updated_at=clock_timestamp()
 WHERE id=j.id RETURNING * INTO j;
 RETURN jsonb_build_object('id',j.id,'lease_id',j.lease_id,'category',j.category,'evidence',j.evidence,'tool',j.delivery_tool);
END $$;
CREATE OR REPLACE FUNCTION sal_ops.finish_evidence_job(p_id uuid,p_lease uuid,p_body jsonb)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; j sal_ops.jobs%ROWTYPE;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF p_body IS NOT NULL AND EXISTS (
  SELECT 1 FROM sal_ops.agent_deliverables
  WHERE workspace_id=w AND job_id=p_id AND commit_lease=p_lease AND body=p_body
 ) THEN RETURN true; END IF;
 IF lim.stopped THEN RETURN false; END IF;
 SELECT * INTO j FROM sal_ops.jobs WHERE workspace_id=w AND id=p_id
  AND delivery_tool IS NOT NULL AND approved_by IS NOT NULL
  AND state='running' AND lease_id=p_lease AND lease_until>clock_timestamp() FOR UPDATE;
 IF NOT FOUND OR NOT sal_ops.evidence_policy_current(w,p_id) OR NOT EXISTS(
  SELECT 1 FROM sal_ops.agent_controls WHERE workspace_id=w AND category=j.category AND NOT paused
 ) THEN RETURN false; END IF;
 IF p_body IS NOT NULL THEN
  IF p_body->'recorded_evidence' IS DISTINCT FROM j.evidence THEN RAISE EXCEPTION 'evidence mismatch'; END IF;
  INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,body,commit_lease)
  VALUES(w,j.id,j.category,j.delivery_tool,p_body,p_lease);
 END IF;
 UPDATE sal_ops.jobs SET state=CASE WHEN p_body IS NOT NULL THEN 'succeeded'
  WHEN attempts>=3 THEN 'failed' ELSE 'queued' END,
  lease_id=NULL,lease_until=NULL,available_at=clock_timestamp()+make_interval(secs=>power(2,attempts)::int),
  updated_at=clock_timestamp() WHERE id=j.id RETURNING * INTO j;
 IF p_body IS NULL THEN
  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  VALUES(w,j.id,'evidence_attempt_failure',
   jsonb_build_object('reason','adapter_failed','attempt',j.attempts,'state',j.state,
    'retry_at',CASE WHEN j.state='queued' THEN j.available_at END));
 END IF;
 RETURN true;
END $$;

COMMIT;
