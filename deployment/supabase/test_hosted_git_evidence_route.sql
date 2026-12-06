-- Disposable full-chain fixture only. Simulate the two scheduler contexts;
-- use the real hosted claim, database fallback, and policy/constraint logic.
BEGIN;
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobid bigint,jobname text,active boolean);
CREATE TABLE cron.job_run_details(
 jobid bigint,runid bigint,status text,job_pid integer,username name,
 start_time timestamptz,end_time timestamptz
);
CREATE OR REPLACE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE sql AS $$
 SELECT 200,'[{"pages":1},[{"countryiso3code":"IND","indicator":{"id":"IT.NET.USER.ZS"},"date":"2022","value":45}]]'
 WHERE r.uri='https://api.worldbank.org/v2/country/IND/indicator/IT.NET.USER.ZS?date=2020:2022&format=json&per_page=10&source=2'
$$;

DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 founder constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 stamp timestamptz:=clock_timestamp(); git_job uuid; market_job uuid; git_policy uuid; market_policy uuid;
BEGIN
 INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES ('market_research',ARRAY['country','indicator']) ON CONFLICT DO NOTHING;
 INSERT INTO sal_ops.agent_controls(workspace_id,category,paused) VALUES(w,'market_research',false),(w,'engineering',false)
 ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
 UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL
 WHERE workspace_id=w AND state IN ('pending','queued','running');
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=8,attempts_used=0 WHERE workspace_id=w;
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['engineering','market_research'],stamp+interval '7 hours',8);
 INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(w,4,48,1,stamp+interval '7 hours');
 INSERT INTO sal_ops.service_renewal_policies
 (workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(w,ARRAY['engineering','market_research'],stamp-interval '1 minute',stamp+interval '7 hours',196,4,48,1);

 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'engineering','route-test-git',founder,founder,jsonb_build_object('source_revision',repeat('a',40)),'git_revision','succeeded')
 RETURNING id INTO git_job;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'market_research','route-test-market',founder,founder,
  '{"country":"IND","indicator":"IT.NET.USER.ZS","start_year":2020,"end_year":2022}','world_bank_indicator','succeeded')
 RETURNING id INTO market_job;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
 SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),jsonb_build_object(
    'category',category,'tool',delivery_tool,'kind','evidence_review','requires_review',true,'recorded_evidence',evidence)
 FROM sal_ops.jobs WHERE id IN (git_job,market_job);
 market_policy:=sal_ops.grant_service_evidence('test-workspace',market_job,6,2);
 git_policy:=sal_ops.grant_service_evidence('test-workspace',git_job,6,1);
 UPDATE sal_ops.service_evidence_policies SET next_due=stamp-interval '3 hours' WHERE id=market_policy;
 UPDATE sal_ops.service_evidence_policies SET next_due=stamp-interval '2 hours' WHERE id=git_policy;
END $$;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
DECLARE claim jsonb;
BEGIN
 claim:=sal_ops.claim_hosted_github_evidence('4250:1','schedule');
 IF claim->>'category' IS DISTINCT FROM 'engineering' OR claim->>'tool' IS DISTINCT FROM 'git_revision'
  OR claim->>'lease_id' IS NULL THEN RAISE EXCEPTION 'mixed grants did not yield the proper Git lease'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 market_policy uuid;
BEGIN
 SELECT p.id INTO STRICT market_policy FROM sal_ops.service_evidence_policies p JOIN sal_ops.jobs j ON j.id=p.template_id
 WHERE j.request_key='route-test-market' AND p.remaining=2 AND p.next_due<now()-interval '2 hours';
 IF EXISTS(SELECT FROM sal_ops.jobs WHERE service_policy_id=market_policy)
  OR (SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id=w)<>1
  OR NOT EXISTS(SELECT FROM sal_ops.job_events e JOIN sal_ops.jobs j ON (j.workspace_id,j.id)=(e.workspace_id,e.job_id)
      WHERE e.event='hosted_evidence_claim' AND j.category='engineering' AND j.state='running'
        AND e.detail->>'lease'=j.lease_id::text)
 THEN RAISE EXCEPTION 'claim changed public grant or lost audited Git lease'; END IF;
 -- Settle the synthetic Git fixture to make concurrency capacity available.
 UPDATE sal_ops.jobs SET state='succeeded',lease_until=NULL,lease_id=NULL
  WHERE workspace_id=w AND category='engineering' AND state='running' AND service_policy_id IS NOT NULL;
 IF has_function_privilege('sal_hourly_worker','sal_ops.materialize_service_evidence(uuid)','EXECUTE')
  OR has_function_privilege('authenticated','sal_ops.materialize_service_evidence(uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'private materializer can be called directly'; END IF;
END $$;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_hosted_github_evidence('4251:1','schedule') IS NOT NULL
 THEN RAISE EXCEPTION 'Git worker materialized a non-Git grant'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

INSERT INTO cron.job VALUES(5,'swapnil-ai-labs-database-evidence-fallback',true);
INSERT INTO cron.job_run_details VALUES(5,4252,'running',pg_backend_pid(),session_user,transaction_timestamp(),NULL);
DO $$
BEGIN
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>1 THEN
  RAISE EXCEPTION 'public grant was not available to database fallback';
 END IF;
 IF NOT EXISTS(SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d
  ON (j.workspace_id,j.id,j.category)=(d.workspace_id,d.job_id,d.category)
  JOIN sal_ops.service_evidence_policies p ON p.id=j.service_policy_id
  WHERE j.request_key='db-cron:4252:market_research' AND j.delivery_tool='world_bank_indicator'
  AND j.state='succeeded' AND p.remaining=1 AND d.commit_lease IS NOT NULL)
 THEN RAISE EXCEPTION 'public grant was not consumed exactly once by its own route'; END IF;
END $$;
ROLLBACK;
