BEGIN;
INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),
 jsonb_build_object('category',category,'tool',delivery_tool,'kind','evidence_review',
 'requires_review',true,'recorded_evidence',evidence)
FROM sal_ops.jobs WHERE request_key='test-template';
UPDATE sal_ops.evidence_schedules SET enabled=false;
UPDATE sal_ops.jobs SET state='cancelled' WHERE state IN ('pending','queued','running');
UPDATE sal_ops.agent_controls SET paused=true;
UPDATE sal_ops.job_limits SET stopped=true,attempt_limit=0 WHERE workspace_id='11111111-1111-1111-1111-111111111111';

SELECT set_config('sal_test.service_policy',sal_ops.grant_service_evidence('test-workspace',
 '10101010-0000-0000-0000-000000000001',1,1)::text,true);

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_github_evidence_job() IS NOT NULL
 OR has_function_privilege('sal_hourly_worker','sal_ops.grant_service_evidence(text,uuid,int,int)','EXECUTE')
 OR has_function_privilege('sal_hourly_worker','sal_ops.release_service_evidence_canary(text,uuid)','EXECUTE')
 OR has_table_privilege('sal_hourly_worker','sal_ops.service_evidence_policies','SELECT')
 THEN RAISE EXCEPTION 'stop or privilege boundary bypassed'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

INSERT INTO sal_ops.service_rolling_budgets(workspace_id,hourly_limit,daily_limit,concurrency_limit,expires_at)
VALUES('11111111-1111-1111-1111-111111111111',1,1,1,clock_timestamp()+interval '2 hours');

SELECT sal_ops.release_service_evidence_canary('test-workspace',current_setting('sal_test.service_policy')::uuid);
SET SESSION AUTHORIZATION sal_hourly_worker;
SELECT set_config('sal_test.service_lease',sal_ops.claim_hosted_github_evidence('123:1','schedule')::text,true);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF NOT EXISTS (
  SELECT FROM sal_ops.jobs j JOIN sal_ops.job_events e ON e.job_id=j.id AND e.event='service_authorized'
  WHERE j.id=(current_setting('sal_test.service_lease')::jsonb->>'id')::uuid
  AND j.state='running' AND j.requested_by IS NULL AND j.approved_by IS NULL
  AND j.service_policy_id=current_setting('sal_test.service_policy')::uuid)
 THEN RAISE EXCEPTION 'service lease or audit identity missing'; END IF;
END $$;

SAVEPOINT before_rolling_budget_checks;
DO $$
DECLARE w uuid:='11111111-1111-1111-1111-111111111111'; proposed uuid:=gen_random_uuid();
BEGIN
 IF sal_ops.service_budget_available(w) OR (SELECT count(*) FROM sal_ops.service_rolling_attempts WHERE workspace_id=w)<>1
 THEN RAISE EXCEPTION 'first admitted lease was not charged'; END IF;
 IF has_table_privilege('sal_hourly_worker','sal_ops.service_rolling_attempts','INSERT')
 OR has_function_privilege('sal_hourly_worker','sal_ops.service_budget_available(uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'worker can mutate or invoke budget policy'; END IF;
 BEGIN
  INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id,attempts,lease_id,lease_until)
  VALUES(proposed,w,'engineering','test-over-cap','{}','git_revision','running',
   current_setting('sal_test.service_policy')::uuid,1,gen_random_uuid(),clock_timestamp()+interval '1 minute');
  RAISE EXCEPTION 'rolling budget allowed a second simultaneous job';
 EXCEPTION WHEN program_limit_exceeded THEN NULL; END;
 UPDATE sal_ops.service_rolling_attempts SET claimed_at=clock_timestamp()-interval '2 hours' WHERE workspace_id=w;
 IF sal_ops.service_budget_available(w) THEN RAISE EXCEPTION 'daily or concurrency budget ignored'; END IF;
 UPDATE sal_ops.service_rolling_attempts SET claimed_at=clock_timestamp()-interval '25 hours' WHERE workspace_id=w;
 IF sal_ops.service_budget_available(w) THEN RAISE EXCEPTION 'active lease omitted from concurrency check'; END IF;
 UPDATE sal_ops.jobs SET lease_until=clock_timestamp()-interval '1 minute'
 WHERE id=(current_setting('sal_test.service_lease')::jsonb->>'id')::uuid;
 IF NOT sal_ops.service_budget_available(w) THEN RAISE EXCEPTION 'old usage did not roll out of budget'; END IF;
 INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id,attempts,lease_id,lease_until)
 VALUES(proposed,w,'engineering','test-under-cap','{}','git_revision','running',
  current_setting('sal_test.service_policy')::uuid,1,gen_random_uuid(),clock_timestamp()+interval '1 minute');
 UPDATE sal_ops.service_rolling_budgets SET revoked_at=clock_timestamp() WHERE workspace_id=w;
 IF sal_ops.service_budget_available(w) THEN RAISE EXCEPTION 'revoked budget admitted a job'; END IF;
END $$;
SET CONSTRAINTS sal_ops.service_rolling_attempts_job_fkey IMMEDIATE;
ROLLBACK TO SAVEPOINT before_rolling_budget_checks;

SAVEPOINT before_recovery;
UPDATE sal_ops.jobs SET lease_until=clock_timestamp()-interval '1 minute'
WHERE id=(current_setting('sal_test.service_lease')::jsonb->>'id')::uuid;
DO $$ BEGIN
 IF (sal_ops.collect_service_activation_health('test-workspace')->>'recovered_jobs')::int<>1
 THEN RAISE EXCEPTION 'recovery event was not recorded'; END IF;
 IF NOT EXISTS(SELECT FROM sal_ops.jobs
  WHERE id=(current_setting('sal_test.service_lease')::jsonb->>'id')::uuid AND state='queued' AND lease_id IS NULL)
 THEN RAISE EXCEPTION 'expired lease was not recovered'; END IF;
END $$;
ROLLBACK TO SAVEPOINT before_recovery;

SAVEPOINT before_revocation;
SELECT sal_ops.revoke_service_evidence('test-workspace',current_setting('sal_test.service_policy')::uuid);
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ DECLARE j jsonb:=current_setting('sal_test.service_lease')::jsonb; BEGIN
 IF sal_ops.finish_evidence_job((j->>'id')::uuid,(j->>'lease_id')::uuid,NULL)
 THEN RAISE EXCEPTION 'revoked policy finished a job'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK TO SAVEPOINT before_recovery;
UPDATE sal_ops.jobs SET lease_until=clock_timestamp()-interval '1 minute'
WHERE id=(current_setting('sal_test.service_lease')::jsonb->>'id')::uuid;
DO $$ BEGIN
 IF (sal_ops.collect_service_activation_health('test-workspace')->>'recovered_jobs')::int<>1
 THEN RAISE EXCEPTION 'recovery event was not recorded'; END IF;
 IF NOT EXISTS(SELECT FROM sal_ops.jobs
  WHERE id=(current_setting('sal_test.service_lease')::jsonb->>'id')::uuid AND state='queued' AND lease_id IS NULL)
 THEN RAISE EXCEPTION 'expired lease was not recovered'; END IF;
END $$;
ROLLBACK TO SAVEPOINT before_recovery;

SAVEPOINT before_revocation;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ DECLARE j jsonb:=current_setting('sal_test.service_lease')::jsonb; BEGIN
 IF NOT sal_ops.finish_evidence_job((j->>'id')::uuid,(j->>'lease_id')::uuid,
   jsonb_build_object('category',j->>'category','tool',j->>'tool','kind','evidence_review',
    'requires_review',true,'recorded_evidence',j->'evidence',
    'source_evidence',jsonb_build_object('commit',j->'evidence'->>'source_revision')))
 THEN RAISE EXCEPTION 'authorized service completion denied'; END IF;
 IF sal_ops.claim_github_evidence_job() IS NOT NULL THEN RAISE EXCEPTION 'canary limit bypassed'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF NOT EXISTS(SELECT FROM sal_ops.job_events WHERE event='hosted_evidence_claim'
  AND job_id=(current_setting('sal_test.service_lease')::jsonb->>'id')::uuid
  AND detail->>'run'='123:1' AND detail->>'event'='schedule'
  AND detail->>'lease'=current_setting('sal_test.service_lease')::jsonb->>'lease_id')
 THEN RAISE EXCEPTION 'hosted provenance missing'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.collect_service_activation_health(text)','EXECUTE')
 THEN RAISE EXCEPTION 'worker can invoke supervisor'; END IF;
 IF (sal_ops.collect_service_activation_health('test-workspace')->>'recovered_jobs')::int<>0
 THEN RAISE EXCEPTION 'healthy completion mutated'; END IF;
END $$;
CREATE TABLE sal_ops.tasks (
 workspace_id uuid NOT NULL,task_id text NOT NULL,category text NOT NULL,title text NOT NULL,
 priority text NOT NULL,status text NOT NULL,evidence_refs jsonb NOT NULL,PRIMARY KEY(workspace_id,task_id)
);
DO $$ DECLARE j uuid:=(current_setting('sal_test.service_lease')::jsonb->>'id')::uuid;
             w uuid:='11111111-1111-1111-1111-111111111111'; result jsonb;
BEGIN
 IF sal_ops.record_verified_scheduled_evidence('test-workspace',j,'999:1')
 THEN RAISE EXCEPTION 'mismatched hosted run accepted'; END IF;
 IF NOT sal_ops.record_verified_scheduled_evidence('test-workspace',j,'123:1')
 THEN RAISE EXCEPTION 'matched hosted lease not accepted'; END IF;
 IF sal_ops.record_verified_scheduled_evidence('test-workspace',j,'123:1')
 THEN RAISE EXCEPTION 'duplicate receipt accepted'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.advance_production_activation(text)','EXECUTE')
 OR has_function_privilege('sal_hourly_worker','sal_ops.record_verified_scheduled_evidence(text,uuid,text)','EXECUTE')
 OR has_function_privilege('sal_hourly_worker','sal_ops.plan_company_work(text)','EXECUTE')
 THEN RAISE EXCEPTION 'worker can control acceptance or rollout'; END IF;
 result:=sal_ops.advance_production_activation('test-workspace');
 IF result->>'status'<>'blocked' THEN RAISE EXCEPTION 'missing envelope bypassed'; END IF;
 INSERT INTO sal_ops.activation_envelopes VALUES(w,ARRAY['engineering','quality'],clock_timestamp()+interval '1 day',100,NULL);
 result:=sal_ops.advance_production_activation('test-workspace');
 IF result->>'target'<>'2' OR result->>'verified'<>'0' OR result->>'grants'<>'0'
 THEN RAISE EXCEPTION 'one cycle advanced rollout: %',result; END IF;
 UPDATE sal_ops.jobs SET state='failed' WHERE request_key='test-dependency';
 result:=sal_ops.plan_company_work('test-workspace');
 IF result->>'new_tasks'<>'1' THEN RAISE EXCEPTION 'failure task missing: %',result; END IF;
 result:=sal_ops.plan_company_work('test-workspace');
 IF result->>'new_tasks'<>'0' THEN RAISE EXCEPTION 'duplicate task generated'; END IF;
END $$;
ROLLBACK;
