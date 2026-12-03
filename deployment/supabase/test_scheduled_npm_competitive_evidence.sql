-- Disposable scheduler and provider fixtures. These are not acceptance records.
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
CREATE SEQUENCE sal_github_http.fetches;
CREATE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE plpgsql AS $$
DECLARE package_name text; downloaded bigint;
BEGIN
 IF r.method<>'GET' THEN RAISE EXCEPTION 'unexpected method'; END IF;
 CASE r.uri
 WHEN 'https://api.npmjs.org/downloads/point/2026-11-16:2026-11-22/react'
   THEN package_name:='react'; downloaded:=1000;
 WHEN 'https://api.npmjs.org/downloads/point/2026-11-16:2026-11-22/preact'
   THEN package_name:='preact'; downloaded:=400;
 ELSE RAISE EXCEPTION 'unexpected fixed host or path'; END CASE;
 PERFORM nextval('sal_github_http.fetches');
 RETURN QUERY SELECT 200,jsonb_build_object('package',package_name,'start','2026-11-16',
 'end','2026-11-22','downloads',downloaded)::text;
END $$;
DO $$
DECLARE req jsonb:='{"first_package":"react","second_package":"preact","start":"2026-11-16","end":"2026-11-22"}';
 pt jsonb:='{"package":"react","start":"2026-11-16","end":"2026-11-22","downloads":1000}';
BEGIN
 IF NOT sal_ops.service_evidence_template_supported('competitive_intelligence','npm_download_comparison',req)
 OR sal_ops.service_evidence_template_supported('research','npm_download_comparison',req)
 OR sal_ops.service_evidence_template_supported('competitive_intelligence','npm_download_comparison',req||'{"first_package":"@s/../../untrusted"}')
 OR sal_ops.service_evidence_template_supported('competitive_intelligence','npm_download_comparison',req||'{"first_package":"react?b=1"}')
 OR sal_ops.service_evidence_template_supported('competitive_intelligence','npm_download_comparison',req||'{"end":"2026-12-22"}')
 OR sal_ops.service_evidence_template_supported('competitive_intelligence','npm_download_comparison',req||'{"second_package":"react"}')
 OR sal_ops.service_evidence_template_supported('competitive_intelligence','npm_download_comparison',req||'{"url":"https://example.com"}')
 OR sal_ops.scheduled_npm_point_url('competitive_intelligence','npm_download_comparison',
   req||'{"first_package":"@org/foo"}',1) IS DISTINCT FROM
   'https://api.npmjs.org/downloads/point/2026-11-16:2026-11-22/%40org%2Ffoo'
 THEN RAISE EXCEPTION 'route allowlist regressed'; END IF;
 IF sal_ops.normalize_scheduled_npm_point(req,1,pt) IS DISTINCT FROM 1000::bigint
 OR sal_ops.normalize_scheduled_npm_point(req,1,pt||'{"package":"preact"}') IS NOT NULL
 OR sal_ops.normalize_scheduled_npm_point(req,1,pt||'{"start":"2026-11-15"}') IS NOT NULL
 OR sal_ops.normalize_scheduled_npm_point(req,1,pt||'{"downloads":"1000"}') IS NOT NULL
 OR sal_ops.normalize_scheduled_npm_point(req,1,pt||'{"downloads":0.1}') IS NOT NULL
 OR sal_ops.normalize_scheduled_npm_point(req,1,pt||'{"downloads":-1}') IS NOT NULL
 OR sal_ops.normalize_scheduled_npm_point(req,1,pt||'{"downloads":10000000000000000}') IS NOT NULL
 THEN RAISE EXCEPTION 'normalization contract regressed'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.scheduled_npm_comparison(jsonb)','execute')
 OR has_function_privilege('authenticated','sal_ops.scheduled_npm_comparison(jsonb)','execute')
 OR has_function_privilege('anon','sal_ops.scheduled_npm_comparison(jsonb)','execute')
 OR has_function_privilege('sal_hourly_worker','sal_ops.database_scheduled_source(text,text,jsonb)','execute')
 OR has_function_privilege('sal_hourly_worker','sal_ops.grant_service_evidence(text,uuid,int,int)','execute')
 THEN RAISE EXCEPTION 'role gained direct execution or grant privileges'; END IF;
END $$;
INSERT INTO sal_ops.agent_profiles VALUES ('competitive_intelligence',ARRAY['first_package','second_package'])
ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES('11111111-1111-1111-1111-111111111111','competitive_intelligence',false)
ON CONFLICT (workspace_id,category) DO UPDATE SET paused=false;
INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
VALUES('99999999-0000-0000-0000-000000000005','11111111-1111-1111-1111-111111111111','competitive_intelligence',
 'fixture-npm-competition','aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 '{"first_package":"react","second_package":"preact","start":"2026-11-16","end":"2026-11-22"}',
 'npm_download_comparison','succeeded');
INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),
 jsonb_build_object('category',category,'tool',delivery_tool,'kind','evidence_review','requires_review',true,'recorded_evidence',evidence)
FROM sal_ops.jobs WHERE request_key='fixture-npm-competition';
SELECT sal_ops.grant_service_evidence('test-workspace','99999999-0000-0000-0000-000000000005',6,2);
INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
VALUES('11111111-1111-1111-1111-111111111111',ARRAY['competitive_intelligence','research'],
 clock_timestamp()+interval '7 hours',100);
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+4
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO cron.job VALUES(5,'swapnil-ai-labs-database-evidence-fallback',true);
INSERT INTO cron.job_run_details VALUES(5,322,'running',pg_backend_pid(),session_user,clock_timestamp(),NULL);
DO $$ BEGIN
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>1 THEN
  RAISE EXCEPTION 'approved npm template did not execute';
 END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN
  RAISE EXCEPTION 'unfinished npm run accepted';
 END IF;
 IF (SELECT last_value FROM sal_github_http.fetches)<>2 THEN
  RAISE EXCEPTION 'wrong number of claim reads';
 END IF;
 IF NOT EXISTS (SELECT FROM sal_ops.agent_deliverables d JOIN sal_ops.jobs j ON j.id=d.job_id
  WHERE j.request_key='db-cron:322:competitive_intelligence'
    AND d.body#>>'{source_evidence,first_minus_second_downloads}'='600') THEN
  RAISE EXCEPTION 'bounded competitive output missing';
 END IF;
END $$;
UPDATE cron.job_run_details SET status='succeeded',end_time=clock_timestamp();
SAVEPOINT before_tamper;
UPDATE sal_ops.agent_deliverables d SET body=jsonb_set(body,'{source_evidence,first_minus_second_downloads}','601')
FROM sal_ops.jobs j WHERE j.id=d.job_id AND j.request_key='db-cron:322:competitive_intelligence';
DO $$ BEGIN
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN
  RAISE EXCEPTION 'tampered evidence accepted';
 END IF;
END $$;
ROLLBACK TO before_tamper;
DO $$ BEGIN
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>1 THEN
  RAISE EXCEPTION 'independent re-fetch did not verify';
 END IF;
 IF (SELECT last_value FROM sal_github_http.fetches)<>6 THEN
  RAISE EXCEPTION 'verifier did not independently read both sources';
 END IF;
 IF (SELECT count(*) FROM sal_ops.verified_scheduled_evidence
   WHERE run_id='9000000000000000322:1' AND category='competitive_intelligence'
    AND provenance='database_schedule')<>1
 THEN RAISE EXCEPTION 'scheduled provenance receipt mismatch'; END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN
  RAISE EXCEPTION 'duplicate verification inserted';
 END IF;
END $$;
ROLLBACK;
