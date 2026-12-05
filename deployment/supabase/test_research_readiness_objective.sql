-- Disposable local schema only. Simulates scheduler rows and verifier outputs.
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE ROLE sal_job_worker;
CREATE ROLE sal_hourly_worker;
CREATE SCHEMA sal_ops;
CREATE SCHEMA cron;
CREATE TABLE sal_ops.workspaces(id uuid PRIMARY KEY,slug text UNIQUE NOT NULL);
CREATE TABLE sal_ops.jobs(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),workspace_id uuid,category text,
 delivery_tool text,state text,evidence jsonb,approved_by uuid,service_policy_id uuid,lease_id uuid,request_key text,lease_until timestamptz);
CREATE TABLE sal_ops.job_events(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,workspace_id uuid,job_id uuid,
 event text,detail jsonb,recorded_at timestamptz DEFAULT clock_timestamp());
CREATE TABLE sal_ops.job_limits(workspace_id uuid PRIMARY KEY,stopped boolean);
CREATE TABLE sal_ops.activation_envelopes(workspace_id uuid PRIMARY KEY,eligible_categories text[],
 expires_at timestamptz,revoked_at timestamptz);
CREATE TABLE sal_ops.service_renewal_policies(workspace_id uuid PRIMARY KEY,eligible_categories text[],
 not_before timestamptz,authorized_until timestamptz,revoked_at timestamptz);
CREATE TABLE sal_ops.spend_limits(workspace_id uuid PRIMARY KEY,cap_microusd bigint,
 reserved_microusd bigint,settled_microusd bigint);
CREATE TABLE sal_ops.agent_controls(workspace_id uuid,category text,paused boolean,PRIMARY KEY(workspace_id,category));
CREATE TABLE sal_ops.service_evidence_policies(id uuid PRIMARY KEY,workspace_id uuid,template_id uuid,
 controller_grant boolean,revoked_at timestamptz,expires_at timestamptz);
CREATE TABLE sal_ops.tasks(workspace_id uuid,task_id text,category text,title text,priority text,
 status text,evidence_refs jsonb,updated_at timestamptz,revision bigint DEFAULT 1,PRIMARY KEY(workspace_id,task_id));
CREATE TABLE sal_ops.company_task_dependencies(workspace_id uuid,task_id text,prerequisite_task_id text,
 PRIMARY KEY(workspace_id,task_id,prerequisite_task_id));
CREATE TABLE sal_ops.company_task_reviews(workspace_id uuid,task_id text,job_id uuid,summary jsonb,reviewed_at timestamptz,
 PRIMARY KEY(workspace_id,task_id));
CREATE TABLE sal_ops.agent_deliverables(workspace_id uuid,job_id uuid,category text,tool text,body jsonb,
 commit_lease uuid,stored_at timestamptz DEFAULT clock_timestamp(),PRIMARY KEY(workspace_id,job_id));
CREATE TABLE sal_ops.verified_scheduled_evidence(workspace_id uuid,job_id uuid,category text,run_id text,
 provenance text,verified_at timestamptz DEFAULT clock_timestamp(),PRIMARY KEY(workspace_id,job_id));
CREATE TABLE sal_ops.run_reports(workspace_id uuid,source text,run_id text,category text,status text,scope text,
 summary jsonb,observed_at timestamptz,completed_at timestamptz,PRIMARY KEY(workspace_id,source,run_id));
CREATE TABLE cron.job(jobid bigint PRIMARY KEY,jobname text,active boolean);
CREATE TABLE cron.job_run_details(runid bigint PRIMARY KEY,jobid bigint,status text,job_pid integer,username name);
CREATE FUNCTION sal_ops.review_company_recovery(text) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"tested":true}'::jsonb $$;
CREATE FUNCTION sal_ops.refresh_verified_company_memory(text) RETURNS integer LANGUAGE sql AS $$ SELECT 1 $$;
CREATE FUNCTION sal_ops.review_model_eval_repeatability(text) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"retained":true}'::jsonb $$;
CREATE FUNCTION sal_ops.run_company_recovery_and_memory(text) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
\ir 080_research_readiness_objective.sql

CREATE FUNCTION sal_ops.fixture_claim(w uuid, role text, cron_run integer, same_scheduler boolean, with_receipt boolean)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE j uuid; i record; policy uuid; lease uuid:=gen_random_uuid(); artifact jsonb;
BEGIN
 SELECT * INTO STRICT i FROM sal_ops.research_readiness_inputs() WHERE category=role;
 SELECT p.id INTO STRICT policy FROM sal_ops.service_evidence_policies p JOIN sal_ops.jobs t ON t.id=p.template_id
 WHERE p.workspace_id=w AND t.category=role;
 INSERT INTO cron.job_run_details VALUES (cron_run,1,'running',CASE WHEN same_scheduler THEN pg_backend_pid() ELSE 0 END,session_user)
 ON CONFLICT (runid) DO UPDATE SET status='running',job_pid=excluded.job_pid;
 INSERT INTO sal_ops.jobs(workspace_id,category,delivery_tool,state,evidence,service_policy_id,lease_id,request_key,lease_until)
 VALUES(w,i.category,i.delivery_tool,'running',i.evidence,policy,lease,'db-cron:'||cron_run||':'||role,clock_timestamp()+interval '1 minute') RETURNING id INTO j;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 VALUES(w,j,'database_scheduled_claim',jsonb_build_object('run_id',cron_run,'lease',lease,'policy_id',policy));
 UPDATE sal_ops.jobs SET state='succeeded',lease_id=NULL WHERE id=j;
 artifact:=CASE role WHEN 'research' THEN
  '{"doi":"10.1093/mind/lix.236.433","title":"Computing Machinery and Intelligence","publication_year":1950}'::jsonb
 ELSE '{"source_url":"https://api.worldbank.org/","latest_observed":{"year":2024,"value":55},"unit":"percent of population"}'::jsonb END;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,body,commit_lease)
 VALUES(w,j,i.category,i.delivery_tool,jsonb_build_object('recorded_evidence',i.evidence,'source_evidence',artifact),lease);
 UPDATE cron.job_run_details SET status='succeeded' WHERE runid=cron_run;
 IF with_receipt THEN
  INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,category,run_id,provenance)
  VALUES(w,j,i.category,'9'||lpad(cron_run::text,18,'0')||':1',
   CASE WHEN same_scheduler THEN 'database_schedule' ELSE 'github_schedule' END);
 END IF;
 RETURN j;
END $$;

DO $$
DECLARE w constant uuid:='a0000000-0000-0000-0000-000000000001';
 other constant uuid:='a0000000-0000-0000-0000-000000000002';
 actor uuid:=gen_random_uuid(); old uuid; unrelated uuid; unsigned uuid; market uuid; research uuid; refresh uuid; r jsonb;
BEGIN
 INSERT INTO sal_ops.workspaces VALUES(w,'test'),(other,'other');
 INSERT INTO sal_ops.job_limits VALUES(w,true),(other,false);
 INSERT INTO sal_ops.activation_envelopes VALUES
  (w,ARRAY['research','market_research'],clock_timestamp()+interval '1 day',NULL),
  (other,ARRAY['research','market_research'],clock_timestamp()+interval '1 day',NULL);
 INSERT INTO sal_ops.spend_limits VALUES(w,0,0,0),(other,0,0,0);
 INSERT INTO sal_ops.service_renewal_policies
 SELECT id,ARRAY['research','market_research'],clock_timestamp()-interval '1 day',clock_timestamp()+interval '1 day',NULL
 FROM sal_ops.workspaces;
 INSERT INTO sal_ops.agent_controls VALUES(w,'research',false),(w,'market_research',false),(w,'ceo',true),
  (other,'research',false),(other,'market_research',false);
 INSERT INTO sal_ops.jobs(workspace_id,category,delivery_tool,state,evidence,approved_by)
 SELECT s.id,i.category,i.delivery_tool,'succeeded',i.evidence,actor
 FROM sal_ops.workspaces s CROSS JOIN sal_ops.research_readiness_inputs() i;
 INSERT INTO sal_ops.service_evidence_policies
 SELECT gen_random_uuid(),workspace_id,id,true,NULL,clock_timestamp()+interval '2 hours' FROM sal_ops.jobs;
 INSERT INTO cron.job VALUES (1,'swapnil-ai-labs-database-evidence-fallback',true);

 IF (sal_ops.run_research_readiness_objective('test')->>'status')<>'stopped' OR EXISTS(SELECT FROM sal_ops.tasks)
 THEN RAISE EXCEPTION 'objective writes under stop'; END IF;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 IF (sal_ops.run_research_readiness_objective('test')->>'status')<>'paused' OR EXISTS(SELECT FROM sal_ops.tasks)
 THEN RAISE EXCEPTION 'paused CEO created objective'; END IF;
 UPDATE sal_ops.agent_controls SET paused=false WHERE workspace_id=w AND category='ceo';
 UPDATE sal_ops.activation_envelopes SET eligible_categories=ARRAY['research'] WHERE workspace_id=w;
 PERFORM sal_ops.run_research_readiness_objective('test');
 IF EXISTS(SELECT FROM sal_ops.tasks) THEN RAISE EXCEPTION 'partial scope created objective'; END IF;
 UPDATE sal_ops.activation_envelopes SET eligible_categories=ARRAY['research','market_research'] WHERE workspace_id=w;

 old:=sal_ops.fixture_claim(w,'research',1,true,true);
 UPDATE sal_ops.service_renewal_policies SET revoked_at=clock_timestamp() WHERE workspace_id=w;
 PERFORM sal_ops.run_research_readiness_objective('test');
 IF EXISTS(SELECT FROM sal_ops.tasks) THEN RAISE EXCEPTION 'revoked standing authorization created an objective'; END IF;
 UPDATE sal_ops.service_renewal_policies SET revoked_at=NULL WHERE workspace_id=w;
 UPDATE sal_ops.service_evidence_policies SET revoked_at=clock_timestamp() WHERE workspace_id=w;
 PERFORM sal_ops.run_research_readiness_objective('test');
 IF EXISTS(SELECT FROM sal_ops.tasks) THEN RAISE EXCEPTION 'revoked template created an objective'; END IF;
 UPDATE sal_ops.service_evidence_policies SET revoked_at=NULL,expires_at=clock_timestamp()-interval '1 hour'
 WHERE workspace_id=w;
 r:=sal_ops.run_company_recovery_and_memory('test');
 IF r->'research_readiness'->>'tasks_created'<>'3' OR r->'recovery'->>'tested'<>'true'
  OR r->>'memory_categories_updated'<>'1' OR r->'model_eval_repeatability'->>'retained'<>'true' THEN RAISE EXCEPTION 'objective planning displaced existing cycle'; END IF;
 IF EXISTS(SELECT FROM sal_ops.research_readiness_claims WHERE job_id=old)
  OR EXISTS(SELECT FROM sal_ops.company_task_reviews) THEN RAISE EXCEPTION 'historical receipt attached'; END IF;

 unrelated:=sal_ops.fixture_claim(other,'research',2,true,true);
 IF EXISTS(SELECT FROM sal_ops.research_readiness_claims) THEN RAISE EXCEPTION 'expired grant accepted a claim'; END IF;
 UPDATE sal_ops.service_evidence_policies SET expires_at=clock_timestamp()+interval '1 hour' WHERE workspace_id=w;
 unsigned:=sal_ops.fixture_claim(w,'research',3,false,true);
 research:=sal_ops.fixture_claim(w,'research',4,true,false);
 market:=sal_ops.fixture_claim(w,'market_research',4,true,true);
 IF (SELECT count(*) FROM sal_ops.research_readiness_claims)<>2
  OR EXISTS(SELECT FROM sal_ops.research_readiness_claims WHERE job_id IN (old,unrelated,unsigned))
 THEN RAISE EXCEPTION 'wrong workspace or non-scheduler claim linked'; END IF;
 PERFORM sal_ops.run_research_readiness_objective('test');
 IF EXISTS(SELECT FROM sal_ops.company_task_reviews WHERE job_id=research)
  OR EXISTS(SELECT FROM sal_ops.run_reports) THEN RAISE EXCEPTION 'job without receipt completed objective'; END IF;

 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,category,run_id,provenance)
 VALUES(w,research,'research','9000000000000000004:1','database_schedule');
 PERFORM sal_ops.run_research_readiness_objective('test');
 IF NOT EXISTS(SELECT FROM sal_ops.run_reports WHERE summary->'citation'->'facts'->>'doi'='10.1093/mind/lix.236.433')
  OR NOT EXISTS(SELECT FROM sal_ops.tasks WHERE task_id='ceo-readiness-market-refresh' AND status='pending')
  OR (SELECT count(*) FROM sal_ops.company_task_reviews)<>2
 THEN RAISE EXCEPTION 'independent reviews did not produce persistent brief and next-cycle work'; END IF;

 -- Attach a new claim with the prior run ID. Even a fixture receipt cannot make
 -- this a fresh execution because the independent schedule identity is reused.
 PERFORM sal_ops.fixture_claim(w,'market_research',4,true,true);
 PERFORM sal_ops.run_research_readiness_objective('test');
 IF EXISTS(SELECT FROM sal_ops.company_task_reviews WHERE task_id='ceo-readiness-market-refresh')
 THEN RAISE EXCEPTION 'same schedule run completed follow-on'; END IF;
 refresh:=sal_ops.fixture_claim(w,'market_research',5,true,true);
 PERFORM sal_ops.run_research_readiness_objective('test');
 IF NOT EXISTS(SELECT FROM sal_ops.company_task_reviews WHERE job_id=refresh
  AND summary->'facts'->>'prior_run_id'='9000000000000000004:1'
  AND summary->'facts'->>'latest_observation_changed'='false')
 THEN RAISE EXCEPTION 'later claim did not compare baseline'; END IF;
 PERFORM sal_ops.run_research_readiness_objective('test');
 IF (SELECT count(*) FROM sal_ops.run_reports)<>1 OR (SELECT count(*) FROM sal_ops.company_task_reviews)<>3
 THEN RAISE EXCEPTION 'replay duplicated durable objective results'; END IF;

 ALTER TABLE sal_ops.research_readiness_claims RENAME TO deliberately_unavailable;
 PERFORM sal_ops.fixture_claim(w,'research',6,true,true);
 r:=sal_ops.run_company_recovery_and_memory('test');
 IF r->'research_readiness'->>'status'<>'failed' OR r->'recovery'->>'tested'<>'true'
  OR NOT EXISTS(SELECT FROM sal_ops.job_events WHERE detail->>'run_id'='6')
 THEN RAISE EXCEPTION 'objective failure interrupted existing scheduler paths'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.run_research_readiness_objective(text)','EXECUTE')
  OR has_function_privilege('authenticated','sal_ops.link_research_readiness_claim()','EXECUTE')
  OR has_table_privilege('sal_job_worker','sal_ops.deliberately_unavailable','INSERT')
 THEN RAISE EXCEPTION 'objective write privilege leaked'; END IF;
END $$;
SELECT 'CEO objective uses future scheduled claims, independent receipts and durable cross-cycle review' AS result;
