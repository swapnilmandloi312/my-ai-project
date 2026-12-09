-- Disposable full-chain fixture. Exercise current activation, hosted claim,
-- founder approval and database fallback with real proposal creation.
BEGIN;
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobid bigint,jobname text,active boolean);
CREATE TABLE cron.job_run_details(
 jobid bigint,runid bigint,status text,job_pid integer,username name,
 start_time timestamptz,end_time timestamptz
);
CREATE OR REPLACE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE sql AS $$
 SELECT 200,'{"status":"ok","message":{"DOI":"10.1093/mind/lix.236.433","title":["Computing Machinery and Intelligence"],"container-title":["Mind"],"issued":{"date-parts":[[1950]]},"type":"journal-article"}}'
 WHERE r.uri='https://api.crossref.org/works/10.1093%2Fmind%2Flix.236.433'
$$;

DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 founder constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 stamp timestamptz:=clock_timestamp(); git_job uuid; research_job uuid;
 git_policy uuid; research_policy uuid; brief uuid; child uuid; sample uuid; category_name text; i int;
 outcome jsonb;
BEGIN
 INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES ('research',ARRAY['doi']),('ceo',ARRAY['snapshot']) ON CONFLICT DO NOTHING;
 INSERT INTO sal_ops.agent_controls(workspace_id,category,paused) VALUES(w,'research',false),(w,'engineering',false)
 ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
 UPDATE sal_ops.jobs SET state='cancelled',lease_id=NULL,lease_until=NULL
 WHERE workspace_id=w AND state IN ('pending','queued','running');
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=8,attempts_used=0 WHERE workspace_id=w;
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['engineering','research'],stamp+interval '7 hours',8);
 INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
 VALUES(w,4,48,1,stamp+interval '7 hours');
 INSERT INTO sal_ops.service_renewal_policies
 (workspace_id,eligible_categories,not_before,authorized_until,weekly_limit,hourly_limit,daily_limit,concurrency_limit)
 VALUES(w,ARRAY['engineering','research'],stamp-interval '1 minute',stamp+interval '7 hours',196,4,48,1);

 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'engineering','isolation-test-git',founder,founder,jsonb_build_object('source_revision',repeat('a',40)),'git_revision','succeeded')
 RETURNING id INTO git_job;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'research','isolation-test-research',founder,founder,
  '{"doi":"10.1093/mind/lix.236.433"}','crossref_doi','succeeded')
 RETURNING id INTO research_job;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
 SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),jsonb_build_object(
    'category',category,'tool',delivery_tool,'kind','evidence_review','requires_review',true,'recorded_evidence',evidence)
 FROM sal_ops.jobs WHERE id IN (git_job,research_job);
 -- Seed the two verified prerequisite identities for each first-cohort
 -- category only in this disposable database; the new deliveries below
 -- genuinely exercise the installed claim and fallback code.
 FOREACH category_name IN ARRAY ARRAY['engineering','research'] LOOP
  FOR i IN 1..2 LOOP
   INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,state)
   VALUES(w,category_name,'fixture-reviewed-'||category_name||i,founder,founder,'{}','succeeded')
   RETURNING id INTO sample;
   INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,category,run_id,provenance)
   VALUES(w,sample,category_name,'425' || i || ':1','github_schedule');
  END LOOP;
 END LOOP;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'ceo','test-isolation-brief',founder,founder,'{"snapshot":"workspace"}','workspace_operations','succeeded')
 RETURNING id INTO brief;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
 VALUES(w,brief,'ceo','workspace_operations',gen_random_uuid(),jsonb_build_object('category','ceo','tool','workspace_operations','kind','evidence_review','requires_review',true,'source_evidence',
  jsonb_build_object('kind','ceo_delegation_brief','proposals',jsonb_build_array(
    jsonb_build_object('category','engineering','template_job_id',git_job),
    jsonb_build_object('category','research','template_job_id',research_job)))));
 PERFORM sal_ops.propose_ceo_delegation_for_actor(w,founder,brief,git_job);
 child:=sal_ops.propose_ceo_delegation_for_actor(w,founder,brief,research_job);
 outcome:=sal_ops.advance_production_activation('test-workspace');
 IF outcome->>'grants' IS DISTINCT FROM '2' THEN
  RAISE EXCEPTION 'pending proposals starved current controller: %',outcome;
 END IF;
 SELECT id INTO STRICT research_policy FROM sal_ops.service_evidence_policies WHERE template_id=research_job;
 SELECT id INTO STRICT git_policy FROM sal_ops.service_evidence_policies WHERE template_id=git_job;
 UPDATE sal_ops.service_evidence_policies SET next_due=stamp-interval '3 hours' WHERE id=research_policy;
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
 research_policy uuid;
BEGIN
 SELECT p.id INTO STRICT research_policy FROM sal_ops.service_evidence_policies p JOIN sal_ops.jobs j ON j.id=p.template_id
 WHERE j.request_key='isolation-test-research' AND p.remaining=2 AND p.next_due<now()-interval '2 hours';
 IF EXISTS(SELECT FROM sal_ops.jobs WHERE service_policy_id=research_policy)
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
INSERT INTO cron.job_run_details VALUES(5,4260,'running',pg_backend_pid(),session_user,transaction_timestamp(),NULL);
DO $$
BEGIN
 IF (SELECT count(*) FROM sal_ops.jobs WHERE request_key LIKE 'ceo-delegation:%'
   AND state='pending' AND approved_by IS NULL AND attempts=0 AND lease_id IS NULL)<>2
 THEN RAISE EXCEPTION 'a proposal was executed or its approval changed'; END IF;
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>1 THEN
  RAISE EXCEPTION 'public grant was not available to database fallback';
 END IF;
 IF NOT EXISTS(SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d
  ON (j.workspace_id,j.id,j.category)=(d.workspace_id,d.job_id,d.category)
  JOIN sal_ops.service_evidence_policies p ON p.id=j.service_policy_id
  WHERE j.request_key='db-cron:4260:research' AND j.delivery_tool='crossref_doi'
  AND j.state='succeeded' AND p.remaining=1 AND d.commit_lease IS NOT NULL)
 THEN RAISE EXCEPTION 'public grant was not consumed exactly once by its own route'; END IF;
 IF (SELECT count(*) FROM sal_ops.jobs WHERE request_key LIKE 'ceo-delegation:%'
   AND state='pending' AND approved_by IS NULL AND attempts=0 AND lease_id IS NULL)<>2
 THEN RAISE EXCEPTION 'fallback modified a pending proposal'; END IF;
END $$;
-- An approved CEO request must still block a new recurring claim for that
-- category. Re-arm the remaining test grant and execute the actual fallback.
UPDATE sal_ops.jobs SET approved_by='aaaaaaaa-0000-0000-0000-000000000001',state='queued'
 WHERE category='research' AND request_key LIKE 'ceo-delegation:%';
UPDATE sal_ops.service_evidence_policies SET next_due=clock_timestamp()-interval '1 minute'
 WHERE template_id=(SELECT id FROM sal_ops.jobs WHERE request_key='isolation-test-research');
UPDATE cron.job_run_details SET status='succeeded' WHERE runid=4260;
INSERT INTO cron.job_run_details VALUES(5,4261,'running',pg_backend_pid(),session_user,transaction_timestamp(),NULL);
DO $$
BEGIN
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>0 THEN
  RAISE EXCEPTION 'fallback no longer honors an approved queued job';
 END IF;
END $$;
ROLLBACK;
