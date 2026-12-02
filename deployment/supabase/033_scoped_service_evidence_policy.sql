BEGIN;

CREATE TABLE sal_ops.service_evidence_policies (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 workspace_id uuid NOT NULL REFERENCES sal_ops.workspaces(id),
 template_id uuid NOT NULL REFERENCES sal_ops.jobs(id),
 worker_role name NOT NULL REFERENCES sal_ops.worker_bindings(role_name),
 granted_by name NOT NULL DEFAULT session_user,
 expires_at timestamptz NOT NULL,
 next_due timestamptz NOT NULL DEFAULT clock_timestamp(),
 remaining int NOT NULL CHECK (remaining BETWEEN 0 AND 24),
 revoked_at timestamptz,
 UNIQUE(workspace_id,id)
);
ALTER TABLE sal_ops.service_evidence_policies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sal_ops.service_evidence_policies FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
ALTER TABLE sal_ops.jobs ALTER COLUMN requested_by DROP NOT NULL,
 ADD COLUMN service_policy_id uuid,
 ADD FOREIGN KEY (workspace_id,service_policy_id) REFERENCES sal_ops.service_evidence_policies(workspace_id,id),
 ADD CONSTRAINT jobs_request_identity CHECK (
  (requested_by IS NOT NULL AND service_policy_id IS NULL)
  OR (requested_by IS NULL AND service_policy_id IS NOT NULL AND approved_by IS NULL AND delivery_tool IS NOT DISTINCT FROM 'git_revision')
 );

-- Only the deployment administrator provisions these grants. The worker gets no
-- table access or grant/revoke capability. No application user is attributed.
CREATE FUNCTION sal_ops.grant_service_evidence(p_slug text,p_template uuid,p_hours int,p_runs int)
RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE w uuid; grant_id uuid;
BEGIN
 IF p_hours IS NULL OR p_hours NOT BETWEEN 1 AND 24 OR p_runs IS NULL OR p_runs NOT BETWEEN 1 AND 24
 THEN RAISE EXCEPTION 'invalid service policy bounds'; END IF;
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF NOT EXISTS (
  SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
  WHERE j.workspace_id=w AND j.id=p_template AND j.state='succeeded' AND j.approved_by IS NOT NULL
  AND j.delivery_tool='git_revision' AND d.tool=j.delivery_tool AND d.commit_lease IS NOT NULL
  AND j.category IN ('engineering','architecture','automation','backend','devops','frontend','quality','technical_writing')
  AND j.evidence=jsonb_build_object('source_revision',j.evidence->>'source_revision')
  AND j.evidence->>'source_revision' ~ '^[0-9a-f]{40}$'
 ) THEN RAISE EXCEPTION 'reviewed GitHub evidence template required'; END IF;
 IF NOT EXISTS (SELECT FROM sal_ops.worker_bindings WHERE role_name='sal_hourly_worker' AND workspace_id=w AND enabled)
 THEN RAISE EXCEPTION 'enabled scoped worker binding required'; END IF;
 IF EXISTS (SELECT FROM sal_ops.service_evidence_policies WHERE workspace_id=w AND template_id=p_template
   AND revoked_at IS NULL AND expires_at>clock_timestamp())
 THEN RAISE EXCEPTION 'active service policy already exists'; END IF;
 INSERT INTO sal_ops.service_evidence_policies(workspace_id,template_id,worker_role,expires_at,remaining)
 VALUES(w,p_template,'sal_hourly_worker',clock_timestamp()+make_interval(hours=>p_hours),p_runs)
 RETURNING id INTO grant_id;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(w,p_template,'service_authorization_granted',jsonb_build_object('policy_id',grant_id,'actor',session_user,
   'worker','sal_hourly_worker','hours',p_hours,'maximum_occurrences',p_runs,'additional_spend_cap',0));
 RETURN grant_id;
END $$;

-- Explicit one-attempt release via the deployment administrator. It does not
-- allow the worker to change the workspace emergency state or budget.
CREATE FUNCTION sal_ops.release_service_evidence_canary(p_slug text,p_policy uuid)
RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE w uuid; target text; lim sal_ops.job_limits%ROWTYPE;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 SELECT j.category INTO target FROM sal_ops.service_evidence_policies p
 JOIN sal_ops.jobs j ON j.workspace_id=p.workspace_id AND j.id=p.template_id
 JOIN sal_ops.spend_limits s ON s.workspace_id=p.workspace_id
 WHERE p.id=p_policy AND p.workspace_id=w AND p.revoked_at IS NULL
 AND p.expires_at>clock_timestamp() AND p.remaining=1
 AND s.cap_microusd=0 AND s.reserved_microusd=0 AND s.settled_microusd=0;
 IF NOT FOUND OR NOT lim.stopped OR lim.attempt_limit<>0 OR lim.attempts_used>=1000
 OR EXISTS(SELECT FROM sal_ops.agent_controls WHERE workspace_id=w AND NOT paused)
 OR EXISTS(SELECT FROM sal_ops.jobs WHERE workspace_id=w AND category=target AND state IN ('pending','queued','running'))
 OR NOT EXISTS(SELECT FROM sal_ops.agent_controls WHERE workspace_id=w AND category=target AND paused)
 THEN RAISE EXCEPTION 'canary requires stopped workspace and isolated eligible category'; END IF;
 UPDATE sal_ops.agent_controls SET paused=false,revision=revision+1,updated_at=clock_timestamp()
 WHERE workspace_id=w AND category=target;
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+1 WHERE workspace_id=w;
 INSERT INTO sal_ops.job_events(workspace_id,event,detail)
 VALUES(w,'service_canary_released',jsonb_build_object('actor',session_user,'policy_id',p_policy,
  'category',target,'maximum_attempts',1,'additional_spend_cap',0));
 RETURN true;
END $$;

CREATE FUNCTION sal_ops.revoke_service_evidence(p_slug text,p_policy uuid)
RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE w uuid; template uuid;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 UPDATE sal_ops.service_evidence_policies SET revoked_at=clock_timestamp()
 WHERE workspace_id=w AND id=p_policy AND revoked_at IS NULL RETURNING template_id INTO template;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(w,template,'service_authorization_revoked',jsonb_build_object('policy_id',p_policy,'actor',session_user));
 RETURN true;
END $$;

CREATE FUNCTION sal_ops.service_evidence_current(w uuid, policy uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT EXISTS (
  SELECT FROM sal_ops.service_evidence_policies p
  JOIN sal_ops.worker_bindings b ON b.role_name=p.worker_role AND b.workspace_id=p.workspace_id AND b.enabled
  JOIN sal_ops.spend_limits s ON s.workspace_id=p.workspace_id
  WHERE p.workspace_id=w AND p.id=policy AND p.worker_role=session_user
    AND p.revoked_at IS NULL AND p.expires_at>statement_timestamp()
    AND s.cap_microusd=0 AND s.reserved_microusd=0 AND s.settled_microusd=0
 )
$$;

CREATE FUNCTION sal_ops.materialize_service_evidence(w uuid)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE plan record; new_job uuid;
BEGIN
 IF (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND state IN ('pending','queued','running'))>=100
 THEN RETURN; END IF;
 SELECT p.id,j.category,j.evidence INTO plan
 FROM sal_ops.service_evidence_policies p
 JOIN sal_ops.jobs j ON j.workspace_id=p.workspace_id AND j.id=p.template_id
 JOIN sal_ops.agent_controls a ON a.workspace_id=j.workspace_id AND a.category=j.category AND NOT a.paused
 WHERE p.workspace_id=w AND p.remaining>0 AND p.next_due<=clock_timestamp() AND sal_ops.service_evidence_current(w,p.id)
 AND NOT EXISTS(SELECT FROM sal_ops.jobs q WHERE q.workspace_id=w AND q.category=j.category AND q.state IN ('pending','queued','running'))
 ORDER BY p.next_due,p.id LIMIT 1;
 IF NOT FOUND THEN RETURN; END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id)
 VALUES(w,plan.category,'service:'||gen_random_uuid(),plan.evidence,'git_revision','queued',plan.id) RETURNING id INTO new_job;
 UPDATE sal_ops.service_evidence_policies SET next_due=clock_timestamp()+interval '1 hour',remaining=remaining-1 WHERE id=plan.id;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(w,new_job,'service_authorized',jsonb_build_object('policy_id',plan.id,'worker',session_user));
END $$;

REVOKE ALL ON FUNCTION sal_ops.grant_service_evidence(text,uuid,int,int),sal_ops.revoke_service_evidence(text,uuid),
 sal_ops.release_service_evidence_canary(text,uuid),
 sal_ops.service_evidence_current(uuid,uuid),sal_ops.materialize_service_evidence(uuid)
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
 IF p_tool='git_revision' THEN PERFORM sal_ops.materialize_service_evidence(w); END IF;
 SELECT q.* INTO j FROM sal_ops.jobs q JOIN sal_ops.agent_controls a ON a.workspace_id=q.workspace_id AND a.category=q.category
 WHERE q.workspace_id=w AND q.delivery_tool IS NOT NULL AND (p_tool IS NULL OR q.delivery_tool=p_tool) AND q.state='queued' AND (q.approved_by IS NOT NULL OR sal_ops.service_evidence_current(w,q.service_policy_id)) AND NOT a.paused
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
  AND delivery_tool IS NOT NULL AND (approved_by IS NOT NULL OR sal_ops.service_evidence_current(w,service_policy_id))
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
