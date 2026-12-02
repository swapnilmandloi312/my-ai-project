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
    'requires_review',true,'recorded_evidence',j->'evidence'))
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
ROLLBACK;
