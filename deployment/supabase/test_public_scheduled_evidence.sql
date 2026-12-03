-- Disposable CI only. No production API calls or claimed provider attestations.
BEGIN;
DO $$
DECLARE
 doi jsonb:='{"doi":"10.1093/mind/lix.236.433"}';
 citation jsonb:='{"status":"ok","message":{"DOI":"10.1093/MIND/LIX.236.433","title":["Computing Machinery and Intelligence"],"container-title":["Mind"],"issued":{"date-parts":[[1950]]},"type":"journal-article"}}';
 market jsonb:='{"country":"IND","indicator":"IT.NET.USER.ZS","start_year":2020,"end_year":2022}';
 values jsonb:='[{"pages":1},[{"countryiso3code":"IND","indicator":{"id":"IT.NET.USER.ZS"},"date":"2022","value":45},{"countryiso3code":"IND","indicator":{"id":"IT.NET.USER.ZS"},"date":"2020","value":null}]]';
 out jsonb;
BEGIN
 IF NOT sal_ops.service_evidence_template_supported('research','crossref_doi',doi)
 OR NOT sal_ops.service_evidence_template_supported('market_research','world_bank_indicator',market)
 OR sal_ops.service_evidence_template_supported('product','crossref_doi',doi)
 OR sal_ops.public_evidence_url('research','crossref_doi','{"doi":"10.1093/a?x=https://example.com"}') IS NOT NULL
 OR sal_ops.public_evidence_url('research','crossref_doi','{"doi":"10.1093/a/../b"}') IS NOT NULL
 OR sal_ops.public_evidence_url('market_research','world_bank_indicator',market||'{"end_year":2040}') IS NOT NULL
 THEN RAISE EXCEPTION 'public source scope incorrect'; END IF;
 IF sal_ops.public_evidence_url('research','crossref_doi',doi)
 IS DISTINCT FROM 'https://api.crossref.org/works/10.1093%2Fmind%2Flix.236.433'
 THEN RAISE EXCEPTION 'Crossref path is not encoded'; END IF;
 out:=sal_ops.normalize_public_evidence('research','crossref_doi',doi,citation);
 IF out->>'doi' IS DISTINCT FROM doi->>'doi' OR out->>'publication_year' IS DISTINCT FROM '1950'
    OR out->>'title' IS DISTINCT FROM 'Computing Machinery and Intelligence'
 THEN RAISE EXCEPTION 'citation validation failed'; END IF;
 IF sal_ops.normalize_public_evidence('research','crossref_doi',doi,
   jsonb_set(citation,'{message,DOI}','"10.1093/other"')) IS NOT NULL
 THEN RAISE EXCEPTION 'mismatched citation accepted'; END IF;
 out:=sal_ops.normalize_public_evidence('market_research','world_bank_indicator',market,values);
 IF out->'observations' IS DISTINCT FROM '[{"year":2020,"value":null},{"year":2021,"value":null},{"year":2022,"value":45}]'::jsonb
    OR out->'latest_observed' IS DISTINCT FROM '{"year":2022,"value":45}'::jsonb
 THEN RAISE EXCEPTION 'bounded market series validation failed'; END IF;
 IF sal_ops.normalize_public_evidence('market_research','world_bank_indicator',market,
   jsonb_set(values,'{1,1,date}','"2022"')) IS NOT NULL
 THEN RAISE EXCEPTION 'duplicate observations accepted'; END IF;
 IF sal_ops.normalize_public_evidence('market_research','world_bank_indicator',market,
   jsonb_set(values,'{1,0,countryiso3code}','"USA"')) IS NOT NULL
 THEN RAISE EXCEPTION 'other country accepted'; END IF;
 IF sal_ops.normalize_public_evidence('market_research','world_bank_indicator',market,'{}') IS NOT NULL
 THEN RAISE EXCEPTION 'malformed response accepted'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.database_scheduled_source(text,text,jsonb)','EXECUTE')
 OR has_function_privilege('sal_hourly_worker','sal_ops.grant_service_evidence(text,uuid,int,int)','EXECUTE')
 THEN RAISE EXCEPTION 'worker acquired private provider or grant privileges'; END IF;
END $$;

INSERT INTO sal_ops.agent_profiles VALUES ('research',ARRAY['doi']),('market_research',ARRAY['country','indicator']);
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES('11111111-1111-1111-1111-111111111111','research',true),
 ('11111111-1111-1111-1111-111111111111','market_research',true);
INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
VALUES('99999999-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','research','fixture-public-research',
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001','{"doi":"10.1093/mind/lix.236.433"}','crossref_doi','succeeded'),
 ('99999999-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','market_research','fixture-public-market',
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 '{"country":"IND","indicator":"IT.NET.USER.ZS","start_year":2020,"end_year":2022}','world_bank_indicator','succeeded');
INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),
 jsonb_build_object('category',category,'tool',delivery_tool,'kind','evidence_review','requires_review',true,'recorded_evidence',evidence)
FROM sal_ops.jobs WHERE request_key LIKE 'fixture-public-%';

DO $$
DECLARE g uuid; w uuid:='11111111-1111-1111-1111-111111111111';
BEGIN
 g:=sal_ops.grant_service_evidence('test-workspace','99999999-0000-0000-0000-000000000001',6,2);
 IF g IS NULL OR sal_ops.grant_service_evidence('test-workspace','99999999-0000-0000-0000-000000000002',6,2) IS NULL
 THEN RAISE EXCEPTION 'approved public template grant failed'; END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id)
 VALUES(w,'research','fixture-service-identity','{"doi":"10.1093/mind/lix.236.433"}','crossref_doi','queued',g);
 BEGIN
  INSERT INTO sal_ops.jobs(workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id)
  VALUES(w,'market_research','fixture-cross-tool','{}','crossref_doi','queued',g);
  RAISE EXCEPTION 'cross-category tool accepted';
 EXCEPTION WHEN check_violation THEN NULL;
 END;
END $$;
-- Minimal scheduler and HTTP fixtures exercise the complete SQL route.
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
 SELECT 200,CASE r.uri
 WHEN 'https://api.crossref.org/works/10.1093%2Fmind%2Flix.236.433'
 THEN '{"status":"ok","message":{"DOI":"10.1093/mind/lix.236.433","title":["Computing Machinery and Intelligence"]}}'
 WHEN 'https://api.worldbank.org/v2/country/IND/indicator/IT.NET.USER.ZS?date=2020:2022&format=json&per_page=10&source=2'
 THEN '[{"pages":1},[{"countryiso3code":"IND","indicator":{"id":"IT.NET.USER.ZS"},"date":"2022","value":45}]]'
 END
$$;
UPDATE sal_ops.jobs SET state='cancelled' WHERE request_key='fixture-service-identity';
INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
VALUES('11111111-1111-1111-1111-111111111111',ARRAY['engineering','research','market_research'],
 clock_timestamp()+interval '7 hours',100);
UPDATE sal_ops.agent_controls SET paused=false
WHERE workspace_id='11111111-1111-1111-1111-111111111111' AND category IN ('research','market_research');
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+2
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.job_events(workspace_id,event,detail)
VALUES('11111111-1111-1111-1111-111111111111','hosted_evidence_claim','{"event":"schedule"}');
INSERT INTO cron.job VALUES(5,'swapnil-ai-labs-database-evidence-fallback',true);
INSERT INTO cron.job_run_details VALUES(5,123,'running',pg_backend_pid(),session_user,clock_timestamp(),NULL);

DO $$ BEGIN
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>2
 THEN RAISE EXCEPTION 'fallback failed or native Git incorrectly suppressed public sources'; END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0
 THEN RAISE EXCEPTION 'unfinished scheduler run accepted'; END IF;
END $$;
UPDATE cron.job_run_details SET status='succeeded',end_time=clock_timestamp();
DO $$ BEGIN
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>2
 THEN RAISE EXCEPTION 'leased public evidence not verified'; END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0
 THEN RAISE EXCEPTION 'same public run verified twice'; END IF;
END $$;
-- A saturated service window defers the next eligible dispatch without creating
-- a job, consuming an attempt, or rolling back a completed result.
INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
VALUES('11111111-1111-1111-1111-111111111111',2,4,1,clock_timestamp()+interval '7 hours');
UPDATE sal_ops.job_limits SET attempt_limit=attempts_used+2 WHERE workspace_id='11111111-1111-1111-1111-111111111111';
UPDATE sal_ops.service_evidence_policies SET remaining=1,next_due=clock_timestamp()-interval '1 minute'
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO cron.job_run_details VALUES(5,124,'running',pg_backend_pid(),session_user,clock_timestamp(),NULL);
DO $$ DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111'; before_attempts int;
BEGIN
 SELECT attempts_used INTO before_attempts FROM sal_ops.job_limits WHERE workspace_id=w;
 IF sal_ops.service_budget_available(w) OR sal_ops.run_database_evidence_fallback('test-workspace')<>0
 THEN RAISE EXCEPTION 'saturated service fallback failed to defer'; END IF;
 IF EXISTS(SELECT FROM sal_ops.jobs WHERE workspace_id=w AND request_key LIKE 'db-cron:124:%')
 OR NOT EXISTS(SELECT FROM sal_ops.job_limits WHERE workspace_id=w AND attempts_used=before_attempts)
 THEN RAISE EXCEPTION 'saturation charged or queued work'; END IF;
END $$;
ROLLBACK;
