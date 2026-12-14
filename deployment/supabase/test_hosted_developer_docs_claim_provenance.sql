-- Disposable founder-approved jobs. No provider access.
BEGIN;
UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL
WHERE state IN ('pending','queued','running');
UPDATE sal_ops.job_limits SET stopped=false,attempts_used=0,attempt_limit=4
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES('developer_relations',ARRAY['source_revision']) ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
 VALUES('11111111-1111-1111-1111-111111111111','developer_relations',false)
 ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 SELECT '11111111-1111-1111-1111-111111111111','developer_relations','hosted-docs-'||n,
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 jsonb_build_object('source_revision',repeat('a',40)),'developer_docs_manifest','queued'
 FROM generate_series(1,2) n;

DO $$ BEGIN
 IF has_function_privilege('authenticated','sal_ops.claim_hosted_developer_docs_evidence(text)','EXECUTE')
 OR has_function_privilege('service_role','sal_ops.claim_hosted_developer_docs_evidence(text)','EXECUTE')
 OR has_function_privilege('sal_job_worker','sal_ops.claim_hosted_developer_docs_evidence(text)','EXECUTE')
 OR has_table_privilege('sal_hourly_worker','sal_ops.job_events','INSERT')
 THEN RAISE EXCEPTION 'hosted Docs provenance privilege boundary failed'; END IF;
END $$;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
DECLARE job jsonb;
BEGIN
 BEGIN
  PERFORM sal_ops.claim_hosted_developer_docs_evidence('123:0');
  RAISE EXCEPTION 'invalid scheduled identity accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 job:=sal_ops.claim_hosted_developer_docs_evidence('123:1');
 IF job IS NULL OR sal_ops.leased_developer_docs_manifest((job->>'id')::uuid,gen_random_uuid()) IS NOT NULL
 OR sal_ops.finish_evidence_job((job->>'id')::uuid,gen_random_uuid(),NULL)
 THEN RAISE EXCEPTION 'missing claim or mismatched lease accepted'; END IF;
 IF sal_ops.claim_hosted_developer_docs_evidence('123:1') IS NOT NULL
 OR sal_ops.claim_hosted_developer_docs_evidence('123:2') IS NOT NULL
 THEN RAISE EXCEPTION 'replayed invocation charged another job'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

DO $$
BEGIN
 IF (SELECT count(*) FROM sal_ops.jobs j JOIN sal_ops.job_events e
   ON (e.workspace_id,e.job_id)=(j.workspace_id,j.id)
   WHERE j.request_key LIKE 'hosted-docs-%' AND e.event='hosted_developer_docs_claim'
   AND e.detail=jsonb_build_object('run','123:1','lease',j.lease_id,'attempt',1,
    'source_revision',repeat('a',40)))<>1
 OR (SELECT sum(attempts) FROM sal_ops.jobs WHERE request_key LIKE 'hosted-docs-%')<>1
 OR EXISTS (SELECT FROM sal_ops.verified_scheduled_evidence WHERE run_id='123:1')
 THEN RAISE EXCEPTION 'unexpected Docs provenance, recurring receipt or charge'; END IF;
END $$;
ROLLBACK;
