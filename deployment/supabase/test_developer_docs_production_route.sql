-- Disposable scheduler and provider fixtures. No production evidence is written.
BEGIN;
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobid bigint,jobname text,active boolean);
CREATE TABLE cron.job_run_details(
 jobid bigint,runid bigint,status text,job_pid integer,username name,
 start_time timestamptz,end_time timestamptz
);
CREATE SCHEMA sal_github_http;
CREATE TYPE sal_github_http.http_header AS (field text,value text);
CREATE TYPE sal_github_http.http_request AS
 (method text,uri text,headers sal_github_http.http_header[],content_type text,content text);
CREATE FUNCTION sal_github_http.http_header(field text,value text)
RETURNS sal_github_http.http_header LANGUAGE sql AS $$
 SELECT (field,value)::sal_github_http.http_header
$$;
CREATE FUNCTION sal_github_http.http_set_curlopt(text,text)
RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
CREATE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE sql AS $$
 SELECT 200,jsonb_build_object('type','file','path',path,'size',500,'sha',repeat('b',40))::text
 FROM unnest(ARRAY['README.md','CONTRIBUTING.md','docs/RELAY_QUICKSTART.md','docs/WORK_RELAY.md']) path
 WHERE r.method='GET' AND r.uri='https://api.github.com/repos/swapnilmandloi312/my-ai-project/contents/'
  ||path||'?ref='||repeat('a',40)
$$;

DO $$
DECLARE request jsonb:=jsonb_build_object('source_revision',repeat('a',40));
BEGIN
 IF NOT sal_ops.service_evidence_template_supported('developer_relations','developer_docs_manifest',request)
 OR sal_ops.service_evidence_template_supported('technical_writing','developer_docs_manifest',request)
 OR sal_ops.service_evidence_template_supported('developer_relations','developer_docs_manifest',request||'{"url":"https://example.test"}')
 OR sal_ops.service_evidence_template_supported('developer_relations','developer_docs_manifest','{"source_revision":"main"}')
 THEN RAISE EXCEPTION 'developer docs scheduled request boundary failed'; END IF;
 IF has_function_privilege('authenticated','sal_ops.claim_developer_docs_job()','execute')
 OR has_function_privilege('service_role','sal_ops.leased_developer_docs_manifest(uuid,uuid)','execute')
 OR has_function_privilege('sal_hourly_worker','sal_ops.developer_docs_manifest(jsonb)','execute')
 OR has_function_privilege('sal_hourly_worker','sal_ops.grant_service_evidence(text,uuid,int,int)','execute')
 THEN RAISE EXCEPTION 'developer docs role boundary failed'; END IF;
END $$;

INSERT INTO sal_ops.agent_profiles(category,required_evidence)
VALUES ('developer_relations',ARRAY['source_revision']);
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES('11111111-1111-1111-1111-111111111111','developer_relations',false);
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+4
WHERE workspace_id='11111111-1111-1111-1111-111111111111';

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',true);
DO $$
DECLARE request jsonb:=jsonb_build_object('source_revision',repeat('a',40)); template uuid;
BEGIN
 template:=public.sal_submit_evidence_job('test-workspace','developer_relations','developer-docs-fixture',request);
 IF template IS NULL OR public.sal_submit_evidence_job('test-workspace','developer_relations','developer-docs-fixture',request)<>template
 OR NOT EXISTS(SELECT FROM jsonb_array_elements(public.sal_pending_evidence_approvals('test-workspace')) item
  WHERE item->>'id'=template::text AND item->>'scope'=repeat('a',40))
 THEN RAISE EXCEPTION 'developer docs submission or approval view failed'; END IF;
 PERFORM set_config('sal_test.developer_docs_template',template::text,true);
END $$;
RESET ROLE;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_developer_docs_job() IS NOT NULL
 THEN RAISE EXCEPTION 'worker claimed a job before founder approval'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

SET LOCAL ROLE authenticated;
SELECT public.sal_approve_readonly_evidence_batch('test-workspace',ARRAY[current_setting('sal_test.developer_docs_template')::uuid]);
RESET ROLE;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
DECLARE job jsonb:=sal_ops.claim_developer_docs_job(); payload jsonb; job_id uuid; lease uuid;
BEGIN
 job_id:=(job->>'id')::uuid;
 lease:=(job->>'lease_id')::uuid;
 IF job_id IS DISTINCT FROM current_setting('sal_test.developer_docs_template')::uuid
 OR sal_ops.leased_developer_docs_manifest(job_id,gen_random_uuid()) IS NOT NULL
 THEN RAISE EXCEPTION 'leased developer docs scope failed'; END IF;
 payload:=sal_ops.leased_developer_docs_manifest(job_id,lease);
 IF payload->>'deliverable_type' IS DISTINCT FROM 'developer_docs_manifest'
 OR jsonb_array_length(payload->'documents') IS DISTINCT FROM 4
 OR NOT sal_ops.finish_evidence_job(job_id,lease,jsonb_build_object('category',job->>'category','tool',job->>'tool',
  'kind','evidence_review','requires_review',true,'recorded_evidence',job->'evidence','source_evidence',payload))
 THEN RAISE EXCEPTION 'leased developer docs delivery failed'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

SELECT sal_ops.grant_service_evidence('test-workspace',current_setting('sal_test.developer_docs_template')::uuid,6,2);
INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
VALUES('11111111-1111-1111-1111-111111111111',ARRAY['developer_relations','engineering'],
 clock_timestamp()+interval '7 hours',100);
INSERT INTO cron.job VALUES(5,'swapnil-ai-labs-database-evidence-fallback',true);

DO $$
DECLARE cycle bigint;
BEGIN
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>0
 OR sal_ops.verify_database_evidence_fallback('test-workspace')<>0
 THEN RAISE EXCEPTION 'manual template counted as scheduled work'; END IF;
 FOREACH cycle IN ARRAY ARRAY[361::bigint,362::bigint] LOOP
  UPDATE sal_ops.service_evidence_policies SET next_due=clock_timestamp() WHERE template_id=
   current_setting('sal_test.developer_docs_template')::uuid;
  INSERT INTO cron.job_run_details VALUES(5,cycle,'running',pg_backend_pid(),session_user,clock_timestamp(),NULL);
  IF sal_ops.run_database_evidence_fallback('test-workspace')<>1
  OR sal_ops.verify_database_evidence_fallback('test-workspace')<>0
  THEN RAISE EXCEPTION 'scheduled developer docs run or unfinished-run rejection failed'; END IF;
  UPDATE cron.job_run_details SET status='succeeded',end_time=clock_timestamp() WHERE runid=cycle;
  IF sal_ops.verify_database_evidence_fallback('test-workspace')<>1
  OR sal_ops.verify_database_evidence_fallback('test-workspace')<>0
  THEN RAISE EXCEPTION 'scheduled developer docs verification or idempotency failed'; END IF;
 END LOOP;
 IF (SELECT count(DISTINCT run_id) FROM sal_ops.verified_scheduled_evidence
  WHERE category='developer_relations' AND provenance='database_schedule')<>2
 THEN RAISE EXCEPTION 'developer docs independent cycle evidence missing'; END IF;
END $$;
ROLLBACK;
