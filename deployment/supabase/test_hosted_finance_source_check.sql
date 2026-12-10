BEGIN;
INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 SELECT workspace_id,category,'fresh-'||category,requested_by,approved_by,evidence,delivery_tool,'queued'
 FROM sal_ops.jobs WHERE request_key IN ('finance','financeops');
SET SESSION AUTHORIZATION sal_hourly_worker;
CREATE FUNCTION pg_temp.finish_fixture(job jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE artifact jsonb; payload jsonb; j uuid; lease uuid;
BEGIN
  IF job IS NULL THEN RAISE EXCEPTION 'missing approved finance fixture'; END IF;
  j:=(job->>'id')::uuid; lease:=(job->>'lease_id')::uuid;
  artifact:=sal_ops.test_product_finance_route(j,lease);
  IF job->>'category'='finance_ops' THEN artifact:=artifact||'{"open_reservation_count":999}'; END IF;
  payload:=jsonb_build_object('category',job->>'category','tool','workspace_operations','kind','evidence_review',
   'source_evidence',artifact,'recorded_evidence',job->'evidence','requires_review',true);
  IF NOT sal_ops.finish_evidence_job(j,lease,payload) OR NOT sal_ops.finish_evidence_job(j,lease,payload)
  THEN RAISE EXCEPTION 'finish or idempotent replay failed'; END IF;
END $$;
SELECT sal_ops.claim_hosted_operations_evidence('101:1')::text AS first_claim \gset
SELECT pg_temp.finish_fixture(:'first_claim'::jsonb);
SELECT sal_ops.claim_hosted_operations_evidence('102:1')::text AS next_claim \gset
SELECT pg_temp.finish_fixture(:'next_claim'::jsonb);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM sal_ops.job_events WHERE event='hosted_finance_source_check')<>2
 OR (SELECT count(*) FROM sal_ops.job_events e JOIN sal_ops.agent_deliverables d
   ON (d.workspace_id,d.job_id)=(e.workspace_id,e.job_id)
   WHERE e.event='hosted_finance_source_check' AND e.detail->>'lease'=d.commit_lease::text
    AND e.detail->'source_matched'=to_jsonb(d.category='finance') AND e.detail->'recurring_acceptance'='false')<>2
 THEN RAISE EXCEPTION 'wrong source comparison, tenant, lease or replay'; END IF;
END $$;
ROLLBACK;
