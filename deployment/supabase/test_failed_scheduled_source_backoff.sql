-- Transactional scheduler fixture. A single released slot per cycle makes
-- repeated admission of the older broken source observable.
BEGIN;
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobid bigint,jobname text,active boolean);
CREATE TABLE cron.job_run_details(jobid bigint,runid bigint,status text,job_pid integer,username name);
CREATE OR REPLACE FUNCTION sal_ops.database_scheduled_source(p_category text,p_tool text,p_request jsonb)
RETURNS jsonb LANGUAGE sql AS $$
 SELECT CASE WHEN p_category='market_research' THEN '{"fixture":"available"}'::jsonb END
$$;

DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 actor constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 study uuid; market uuid; failed_policy uuid; ready_policy uuid;
 prior_attempts integer; before_run timestamptz; retry_after timestamptz;
BEGIN
 INSERT INTO sal_ops.agent_profiles VALUES ('research',ARRAY['doi']),('market_research',ARRAY['country']);
 INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
 VALUES(w,'research',false),(w,'market_research',false);
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'research','broken-source-template',actor,actor,'{"doi":"10.1093/mind/lix.236.433"}','crossref_doi','succeeded')
 RETURNING id INTO study;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES(w,'market_research','ready-source-template',actor,actor,
  '{"country":"IND","indicator":"IT.NET.USER.ZS","start_year":2020,"end_year":2022}','world_bank_indicator','succeeded')
 RETURNING id INTO market;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
 SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),
  jsonb_build_object('category',category,'tool',delivery_tool,'kind','evidence_review','requires_review',true,'recorded_evidence',evidence)
 FROM sal_ops.jobs WHERE id IN (study,market);
 failed_policy:=sal_ops.grant_service_evidence('test-workspace',study,6,2);
 ready_policy:=sal_ops.grant_service_evidence('test-workspace',market,6,2);
 UPDATE sal_ops.service_evidence_policies SET next_due=clock_timestamp()-interval '6 hours' WHERE id=failed_policy;
 UPDATE sal_ops.service_evidence_policies SET next_due=clock_timestamp()-interval '5 hours' WHERE id=ready_policy;
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['research','market_research'],clock_timestamp()+interval '7 hours',100);
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+1 WHERE workspace_id=w RETURNING attempts_used INTO prior_attempts;
 INSERT INTO cron.job VALUES(5,'swapnil-ai-labs-database-evidence-fallback',true);
 INSERT INTO cron.job_run_details VALUES(5,98701,'running',pg_backend_pid(),session_user);
 before_run:=clock_timestamp();
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>0 THEN RAISE EXCEPTION 'broken source produced output'; END IF;
 SELECT next_due INTO STRICT retry_after FROM sal_ops.service_evidence_policies WHERE id=failed_policy AND remaining=2;
 IF retry_after<before_run+interval '55 minutes' OR retry_after>clock_timestamp()+interval '55 minutes'
 OR NOT EXISTS (SELECT FROM sal_ops.jobs WHERE workspace_id=w AND service_policy_id=failed_policy AND state='failed')
 THEN RAISE EXCEPTION 'broken source did not receive bounded cooldown'; END IF;
 UPDATE sal_ops.job_limits SET attempt_limit=attempts_used+1 WHERE workspace_id=w;
 UPDATE cron.job_run_details SET status='succeeded';
 INSERT INTO cron.job_run_details VALUES(5,98702,'running',pg_backend_pid(),session_user);
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>1
 THEN RAISE EXCEPTION 'next dispatch did not complete a job'; END IF;
 IF NOT EXISTS (
  SELECT FROM sal_ops.jobs WHERE workspace_id=w AND service_policy_id=ready_policy AND state='succeeded')
 THEN RAISE EXCEPTION 'broken source starved dependency-ready work'; END IF;
 IF (SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id=w)<>prior_attempts+2
 OR (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND service_policy_id=failed_policy)<>1
 OR EXISTS (SELECT FROM sal_ops.verified_scheduled_evidence WHERE workspace_id=w AND category IN ('research','market_research'))
 THEN RAISE EXCEPTION 'unexpected attempt or invented verification'; END IF;
END $$;
ROLLBACK;
