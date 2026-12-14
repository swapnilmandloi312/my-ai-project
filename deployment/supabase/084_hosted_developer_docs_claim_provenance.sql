BEGIN;

-- The scheduled worker offers at most one Docs claim in a GitHub workflow run.
-- A transport retry or a GitHub rerun must not charge a second approved job.
CREATE UNIQUE INDEX hosted_developer_docs_run_once ON sal_ops.job_events
 (workspace_id, (split_part(detail->>'run', ':', 1)))
 WHERE event='hosted_developer_docs_claim';

CREATE FUNCTION sal_ops.claim_hosted_developer_docs_evidence(p_run text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; job jsonb;
BEGIN
 IF p_run IS NULL OR p_run !~ '^[1-9][0-9]{0,19}:[1-9][0-9]{0,5}$' THEN
  RAISE EXCEPTION 'invalid hosted invocation' USING ERRCODE='22023';
 END IF;
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 -- Use the broker's lock before testing replay, so concurrent invocations agree.
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF EXISTS (SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w
  AND e.event='hosted_developer_docs_claim'
  AND split_part(e.detail->>'run',':',1)=split_part(p_run,':',1)) THEN RETURN NULL; END IF;
 job:=sal_ops.claim_developer_docs_job();
 IF job IS NULL THEN RETURN NULL; END IF;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 SELECT j.workspace_id,j.id,'hosted_developer_docs_claim',
  jsonb_build_object('run',p_run,'lease',j.lease_id,'attempt',j.attempts,
   'source_revision',j.evidence->>'source_revision')
 FROM sal_ops.jobs j WHERE j.workspace_id=w AND j.id=(job->>'id')::uuid
  AND j.lease_id=(job->>'lease_id')::uuid AND j.state='running'
  AND j.service_policy_id IS NULL AND j.approved_by IS NOT NULL
  AND sal_ops.is_developer_docs_request(j.category,j.delivery_tool,j.evidence);
 IF NOT FOUND THEN RAISE EXCEPTION 'Docs claim provenance mismatch'; END IF;
 RETURN job;
END $$;

REVOKE ALL ON FUNCTION sal_ops.claim_hosted_developer_docs_evidence(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION sal_ops.claim_hosted_developer_docs_evidence(text) TO sal_hourly_worker;

COMMIT;
