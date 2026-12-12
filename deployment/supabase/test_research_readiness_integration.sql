-- Disposable integration fixture, after the full Founder scheduler migration
-- chain including the Docs lane, failure backoff and 087. Runs the real fallback and independent
-- verifier. Only provider responses and cron control rows are simulated.
-- This LAST test uses multiple transactions to preserve the real now() event
-- default. Use only on a disposable CI database, then discard the database.
BEGIN;
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobid bigint, jobname text, active boolean);
CREATE TABLE cron.job_run_details(
 jobid bigint,runid bigint,status text,job_pid integer,username name,
 start_time timestamptz,end_time timestamptz
);
CREATE OR REPLACE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE sql AS $$
 SELECT 200,CASE r.uri
 WHEN 'https://api.crossref.org/works/10.1093%2Fmind%2Flix.236.433' THEN
   '{"status":"ok","message":{"DOI":"10.1093/mind/lix.236.433","title":["Computing Machinery and Intelligence"],"issued":{"date-parts":[[1950]]}}}'
 WHEN 'https://api.worldbank.org/v2/country/IND/indicator/IT.NET.USER.ZS?date=2020:2024&format=json&per_page=10&source=2' THEN
   jsonb_build_array('{"pages":1}'::jsonb,jsonb_build_array(jsonb_build_object(
     'countryiso3code','IND','indicator','{"id":"IT.NET.USER.ZS"}'::jsonb,'date','2024',
     'value',coalesce(nullif(current_setting('sal_test.readiness_market_value',true),''),'55')::int)))::text
 END WHERE r.method='GET'
$$;

DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 founder constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 stamp timestamptz:=clock_timestamp(); refs record; reviewed_template uuid; grant_id uuid;
 initial bigint:=8801; later bigint:=8802; initial_receipt text; later_receipt text;
BEGIN
 initial_receipt:='9'||lpad(initial::text,18,'0')||':1';
 later_receipt:='9'||lpad(later::text,18,'0')||':1';
 INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES ('ceo',ARRAY['snapshot']),('research',ARRAY['doi']),('market_research',ARRAY['country','indicator'])
 ON CONFLICT DO NOTHING;
 INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
 VALUES(w,'ceo',false),(w,'research',false),(w,'market_research',false) ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
 UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL
 WHERE workspace_id=w AND state IN ('pending','queued','running');
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+4 WHERE workspace_id=w;
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 SELECT w,ARRAY['research','market_research'],stamp+interval '7 hours',attempt_limit FROM sal_ops.job_limits WHERE workspace_id=w;
 INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(w,4,48,1,stamp+interval '7 hours');
 INSERT INTO sal_ops.service_renewal_policies(workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(w,ARRAY['research','market_research'],stamp-interval '1 minute',stamp+interval '7 hours',196,4,48,1);

 FOR refs IN SELECT * FROM sal_ops.research_readiness_inputs() LOOP
  INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
  VALUES(w,refs.category,'readiness-integration-'||refs.category,founder,founder,refs.evidence,refs.delivery_tool,'succeeded')
  RETURNING id INTO reviewed_template;
  INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
  VALUES(w,reviewed_template,refs.category,refs.delivery_tool,gen_random_uuid(),
    jsonb_build_object('category',refs.category,'tool',refs.delivery_tool,'kind','evidence_review','requires_review',true,
      'recorded_evidence',refs.evidence,
      'source_evidence',sal_ops.database_scheduled_source(refs.category,refs.delivery_tool,refs.evidence)));
  grant_id:=sal_ops.grant_service_evidence('test-workspace',reviewed_template,6,
    CASE WHEN refs.category='research' THEN 1 ELSE 2 END);
  UPDATE sal_ops.service_evidence_policies SET controller_grant=true WHERE id=grant_id;
 END LOOP;
 INSERT INTO cron.job VALUES(5,'swapnil-ai-labs-database-evidence-fallback',true);
 IF sal_ops.run_research_readiness_objective('test-workspace')->>'tasks_created'<>'3'
 OR EXISTS(SELECT FROM sal_ops.research_readiness_claims WHERE workspace_id=w)
 THEN RAISE EXCEPTION 'staging did not create exactly three tasks without claiming prior templates'; END IF;

END $$;
COMMIT;

BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 initial constant bigint:=8801; later constant bigint:=8802;
 initial_receipt text:='9'||lpad(initial::text,18,'0')||':1';
 later_receipt text:='9'||lpad(later::text,18,'0')||':1';
BEGIN
 INSERT INTO cron.job_run_details VALUES(5,initial,'running',pg_backend_pid(),session_user,transaction_timestamp(),NULL);
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>2
 THEN RAISE EXCEPTION 'real fallback did not execute both staged categories'; END IF;
 IF (SELECT count(*) FROM sal_ops.research_readiness_claims l
   JOIN sal_ops.jobs j ON (j.workspace_id,j.id)=(l.workspace_id,l.job_id)
   JOIN sal_ops.job_events e ON (e.id,e.workspace_id,e.job_id)=(l.claim_event_id,l.workspace_id,l.job_id)
   JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id)=(j.workspace_id,j.id)
   WHERE l.workspace_id=w AND j.request_key='db-cron:'||initial||':'||j.category
    AND e.detail->>'lease'=d.commit_lease::text AND e.detail->>'policy_id'=j.service_policy_id::text)<>2
 THEN RAISE EXCEPTION 'claim records did not preserve both real matching lease/policy pairs'; END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN RAISE EXCEPTION 'running cron verified'; END IF;
 PERFORM sal_ops.run_company_recovery_and_memory('test-workspace');
 IF EXISTS(SELECT FROM sal_ops.company_task_reviews WHERE workspace_id=w AND task_id LIKE 'ceo-readiness-%')
 THEN RAISE EXCEPTION 'unverified outputs completed assignments'; END IF;

 UPDATE cron.job_run_details SET status='succeeded',end_time=clock_timestamp() WHERE runid=initial;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>2 THEN RAISE EXCEPTION 'first-run source re-fetch did not verify'; END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN RAISE EXCEPTION 'same first run reverified'; END IF;
 PERFORM sal_ops.run_company_recovery_and_memory('test-workspace');
 IF (SELECT count(*) FROM sal_ops.company_task_reviews WHERE workspace_id=w
       AND task_id IN ('ceo-readiness-citation','ceo-readiness-market') AND summary->>'run_id'=initial_receipt)<>2
 OR NOT EXISTS(SELECT FROM sal_ops.run_reports WHERE workspace_id=w AND run_id='ceo-readiness-source-brief'
   AND summary#>>'{india_internet_use_baseline,facts,latest_observed,value}'='55')
 OR NOT EXISTS(SELECT FROM sal_ops.company_task_dependencies WHERE workspace_id=w
   AND task_id='ceo-readiness-market-refresh' AND prerequisite_task_id='ceo-readiness-brief')
 THEN RAISE EXCEPTION 'independent receipts did not make durable source brief and first downstream dependency'; END IF;

END $$;
COMMIT;

BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 initial constant bigint:=8801; later constant bigint:=8802;
 initial_receipt text:='9'||lpad(initial::text,18,'0')||':1';
 later_receipt text:='9'||lpad(later::text,18,'0')||':1';
 response jsonb;
BEGIN
 -- Alter only this disposable fixture's due time, not the real clock or any
 -- execution gate. Change the mock provider observation for the later cycle.
 UPDATE sal_ops.service_evidence_policies SET next_due=clock_timestamp()-interval '1 second'
 WHERE workspace_id=w AND remaining>0;
 PERFORM set_config('sal_test.readiness_market_value','56',true);
 INSERT INTO cron.job_run_details VALUES(5,later,'running',pg_backend_pid(),session_user,transaction_timestamp(),NULL);
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>1 THEN RAISE EXCEPTION 'later Market cycle was not dispatched once'; END IF;
 UPDATE cron.job_run_details SET status='succeeded',end_time=clock_timestamp() WHERE runid=later;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>1 THEN RAISE EXCEPTION 'later Market cycle was not re-fetched and verified'; END IF;
 PERFORM sal_ops.run_company_recovery_and_memory('test-workspace');
 PERFORM sal_ops.run_company_recovery_and_memory('test-workspace');
 IF NOT EXISTS(SELECT FROM sal_ops.company_task_reviews WHERE workspace_id=w AND task_id='ceo-readiness-market-refresh'
   AND summary->>'run_id'=later_receipt AND summary#>>'{facts,prior_run_id}'=initial_receipt
   AND summary#>>'{facts,latest_observation_changed}'='true')
 OR (SELECT count(*) FROM sal_ops.company_task_reviews WHERE workspace_id=w AND task_id LIKE 'ceo-readiness-%')<>3
 OR (SELECT count(*) FROM sal_ops.run_reports WHERE workspace_id=w AND run_id='ceo-readiness-source-brief')<>1
 THEN RAISE EXCEPTION 'later independent comparison or idempotency failed'; END IF;
 IF (SELECT sum(jsonb_array_length(s.sources)) FROM sal_ops.readiness_memory_sources(w) s) IS DISTINCT FROM 3
 OR EXISTS (SELECT FROM sal_ops.readiness_memory_sources(gen_random_uuid()))
 OR has_function_privilege('sal_hourly_worker','sal_ops.readiness_memory_sources(uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'readiness memory failed to link three verified reviews with tenant isolation'; END IF;
 IF has_function_privilege('authenticated','sal_ops.readiness_memory_sources(uuid)','EXECUTE')
 OR NOT has_function_privilege('authenticated','public.sal_read_verified_company_memory(text)','EXECUTE')
 THEN RAISE EXCEPTION 'memory API ACL changed'; END IF;
 PERFORM set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',true);
 response:=public.sal_read_verified_company_memory('test-workspace');
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(response) m
  WHERE m->>'category'='market_research' AND m->>'run_id'=later_receipt
  AND jsonb_array_length(m->'readiness_sources')=2
  AND EXISTS(SELECT FROM jsonb_array_elements(m->'readiness_sources') s
   WHERE s->>'task_id'='ceo-readiness-market' AND s->>'run_id'=initial_receipt))
 OR NOT EXISTS(SELECT FROM jsonb_array_elements(response) m
  WHERE m->>'category'='research' AND jsonb_array_length(m->'readiness_sources')=1)
 THEN RAISE EXCEPTION 'member memory API lost historical readiness evidence'; END IF;
 PERFORM set_config('request.jwt.claim.sub',gen_random_uuid()::text,true);
 BEGIN
  PERFORM public.sal_read_verified_company_memory('test-workspace');
  RAISE EXCEPTION 'non-member read company memory';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 IF has_function_privilege('sal_hourly_worker','sal_ops.run_research_readiness_objective(text)','EXECUTE')
 OR has_table_privilege('sal_hourly_worker','sal_ops.research_readiness_claims','INSERT')
 OR has_table_privilege('authenticated','sal_ops.research_readiness_claims','INSERT')
 OR NOT has_function_privilege('sal_hourly_worker','sal_ops.claim_hosted_operations_evidence(text)','EXECUTE')
 THEN RAISE EXCEPTION 'objective changed expected role boundaries'; END IF;
END $$;
ROLLBACK; -- the database itself is disposable; earlier setup/run is committed for real timestamps.
