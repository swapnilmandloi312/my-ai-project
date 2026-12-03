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
CREATE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE sql AS $$
 SELECT 200,jsonb_build_array(jsonb_build_object('pages',1),
  jsonb_agg(jsonb_build_object('countryiso3code','IND','indicator',jsonb_build_object('id',fixture.indicator),
   'date',year::text,'value',(year-fixture.first_year)*2)))::text
 FROM (VALUES ('IT.NET.USER.ZS',2010,2017),('SP.POP.TOTL',2013,2022)) fixture(indicator,first_year,last_year)
 CROSS JOIN LATERAL generate_series(fixture.first_year,fixture.last_year) year
 WHERE r.uri=format('https://api.worldbank.org/v2/country/IND/indicator/%s?date=%s:%s&format=json&per_page=10&source=2',
  fixture.indicator,fixture.first_year,fixture.last_year)
$$;

DO $$
DECLARE req jsonb:='{"country":"IND","indicator":"IT.NET.USER.ZS","start_year":2010,"end_year":2017}';
 full_window jsonb:='{"country":"IND","indicator":"SP.POP.TOTL","start_year":2013,"end_year":2022}';
 out jsonb; series jsonb;
BEGIN
 IF sal_ops.service_evidence_template_supported('market_research','world_bank_forecast',req)
 OR sal_ops.service_evidence_template_supported('model_eval','world_bank_quality',req)
 OR sal_ops.service_evidence_template_supported('model_eval','world_bank_forecast',req||'{"end_year":2016}')
 OR sal_ops.service_evidence_template_supported('model_eval','world_bank_forecast',full_window||'{"end_year":2023}')
 OR sal_ops.service_evidence_template_supported('model_eval','world_bank_forecast',req||'{"start_year":"bad"}')
 OR sal_ops.service_evidence_template_supported('data_engineering','world_bank_quality',req||'{"url":"https://example.com"}')
 THEN RAISE EXCEPTION 'invalid analysis admitted'; END IF;
 out:=sal_ops.database_scheduled_source('model_eval','world_bank_forecast',req);
 IF out->>'deliverable_type' IS DISTINCT FROM 'temporal_forecast_model_evaluation'
 OR out->>'lowest_holdout_mae' IS DISTINCT FROM 'linear_trend'
 OR (out#>>'{scores,persistence,mean_absolute_error}')::numeric IS DISTINCT FROM 4
 OR (out#>>'{scores,linear_trend,mean_absolute_error}')::numeric IS DISTINCT FROM 0
 OR jsonb_array_length(out->'training') IS DISTINCT FROM 5
 OR out#>>'{holdout,0,year}' IS DISTINCT FROM '2015'
 THEN RAISE EXCEPTION 'incorrect temporal holdout evaluation: %',out; END IF;
 out:=sal_ops.database_scheduled_source('model_eval','world_bank_forecast',full_window);
 IF jsonb_array_length(out->'training') IS DISTINCT FROM 7
 OR out#>>'{holdout,0,year}' IS DISTINCT FROM '2020'
 OR out#>>'{holdout,2,year}' IS DISTINCT FROM '2022'
 OR (out#>>'{scores,linear_trend,mean_absolute_error}')::numeric IS DISTINCT FROM 0
 THEN RAISE EXCEPTION 'ten-year approved template failed the scheduled forecast route: %',out; END IF;
 series:=sal_ops.database_scheduled_source('market_research','world_bank_indicator',req);
 series:=jsonb_set(jsonb_set(series,'{observations,0,value}','null'),'{observations,1,value}','101');
 out:=sal_ops.project_world_bank_analysis('data_engineering','world_bank_quality',req,series);
 IF out->>'quality_status' IS DISTINCT FROM 'review_required'
 OR out->'missing_years' IS DISTINCT FROM '[2010]'::jsonb
 OR out->'invalid_value_years' IS DISTINCT FROM '[2011]'::jsonb
 OR out->>'observed' IS DISTINCT FROM '7'
 OR sal_ops.project_world_bank_analysis('model_eval','world_bank_forecast',req,series) IS NOT NULL
 THEN RAISE EXCEPTION 'incomplete or invalid values misclassified'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.project_world_bank_analysis(text,text,jsonb,jsonb)','execute')
 OR has_function_privilege('sal_hourly_worker','sal_ops.database_scheduled_source(text,text,jsonb)','execute')
 OR has_function_privilege('sal_hourly_worker','sal_ops.grant_service_evidence(text,uuid,int,int)','execute')
 THEN RAISE EXCEPTION 'worker gained analysis or grant privileges'; END IF;
END $$;

INSERT INTO sal_ops.agent_profiles VALUES
 ('data_engineering',ARRAY['country','indicator']),('model_eval',ARRAY['country','indicator']);
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES('11111111-1111-1111-1111-111111111111','data_engineering',false),
 ('11111111-1111-1111-1111-111111111111','model_eval',false);
INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
SELECT job_id,'11111111-1111-1111-1111-111111111111',category,'fixture-analysis-'||category,
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 '{"country":"IND","indicator":"IT.NET.USER.ZS","start_year":2010,"end_year":2017}',tool,'succeeded'
FROM (VALUES ('99999999-0000-0000-0000-000000000003'::uuid,'data_engineering','world_bank_quality'),
 ('99999999-0000-0000-0000-000000000004'::uuid,'model_eval','world_bank_forecast')) x(job_id,category,tool);
INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),
 jsonb_build_object('category',category,'tool',delivery_tool,'kind','evidence_review','requires_review',true,'recorded_evidence',evidence)
FROM sal_ops.jobs WHERE request_key LIKE 'fixture-analysis-%';
SELECT sal_ops.grant_service_evidence('test-workspace','99999999-0000-0000-0000-000000000003',6,2);
SELECT sal_ops.grant_service_evidence('test-workspace','99999999-0000-0000-0000-000000000004',6,2);
INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
VALUES('11111111-1111-1111-1111-111111111111',ARRAY['data_engineering','model_eval'],
 clock_timestamp()+interval '7 hours',100);
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+4
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO cron.job VALUES(5,'swapnil-ai-labs-database-evidence-fallback',true);
INSERT INTO cron.job_run_details VALUES(5,321,'running',pg_backend_pid(),session_user,clock_timestamp(),NULL);
DO $$ BEGIN
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>2 THEN
  RAISE EXCEPTION 'reviewed analysis routes did not execute';
 END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN
  RAISE EXCEPTION 'unfinished analysis scheduler run accepted';
 END IF;
END $$;
UPDATE cron.job_run_details SET status='succeeded',end_time=clock_timestamp();
DO $$ BEGIN
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>2 THEN
  RAISE EXCEPTION 'completed analyses were not independently verified';
 END IF;
 IF (SELECT count(*) FROM sal_ops.verified_scheduled_evidence
   WHERE run_id='9000000000000000321:1' AND category IN ('data_engineering','model_eval')
    AND provenance='database_schedule')<>2
 THEN RAISE EXCEPTION 'scheduled provenance receipt mismatch'; END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN
  RAISE EXCEPTION 'duplicate verification inserted';
 END IF;
END $$;
ROLLBACK;
