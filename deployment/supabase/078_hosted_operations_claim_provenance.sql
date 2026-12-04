BEGIN;

-- Preserve a run/lease join for independent review. Runner metadata alone
-- cannot create a verified receipt or confer recurring authorization.
CREATE FUNCTION sal_ops.claim_hosted_operations_evidence(p_run text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE job jsonb;
BEGIN
 IF p_run IS NULL OR p_run !~ '^[0-9]{1,20}:[0-9]{1,6}$'
 THEN RAISE EXCEPTION 'invalid hosted invocation' USING ERRCODE='22023'; END IF;
 job:=sal_ops.claim_operations_evidence_job();
 IF job IS NULL THEN RETURN NULL; END IF;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 SELECT j.workspace_id,j.id,'hosted_operations_claim',
  jsonb_build_object('run',p_run,'lease',j.lease_id,'attempt',j.attempts)
 FROM sal_ops.jobs j WHERE j.id=(job->>'id')::uuid;
 RETURN job;
END $$;
REVOKE ALL ON FUNCTION sal_ops.claim_hosted_operations_evidence(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION sal_ops.claim_hosted_operations_evidence(text) TO sal_hourly_worker;

COMMIT;
