-- Isolated fixture for hosted provenance and the private task shape.
ALTER TABLE sal_ops.verified_scheduled_evidence ADD COLUMN IF NOT EXISTS provenance text NOT NULL DEFAULT 'github_schedule';
CREATE TABLE sal_ops.tasks (
 workspace_id uuid NOT NULL,task_id text NOT NULL,category text NOT NULL,title text NOT NULL,
 priority text NOT NULL,status text NOT NULL,evidence_refs jsonb NOT NULL,
 revision bigint NOT NULL DEFAULT 1,updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(workspace_id,task_id)
);

-- The migration commits its own transaction. The CI database is disposable.
\ir 048_ceo_dependency_checkpoints.sql

DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 owner_id constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 failed_job uuid; different_job uuid; accepted_job uuid; result jsonb; follow_up text;
 input_data constant jsonb:='{"source_revision":"abcdef0123456789abcdef0123456789abcdef01"}';
 artifact constant jsonb:='{"category":"engineering","tool":"git_revision","kind":"evidence_review","requires_review":true}';
BEGIN
 INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES('engineering',ARRAY['source_revision']) ON CONFLICT DO NOTHING;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,state,delivery_tool,attempts)
 VALUES(w,'engineering','ceo-test-failure',owner_id,owner_id,input_data,'failed','git_revision',3)
 RETURNING id INTO failed_job;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail,recorded_at)
 VALUES(w,failed_job,'service_recovery','{"reason":"lease_expired","attempt":3,"state":"failed"}',transaction_timestamp()-interval '1 second');
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 PERFORM sal_ops.plan_company_work('test-workspace');
 follow_up:='ceo-verify-recovery-'||failed_job;
 result:=sal_ops.review_company_recovery('test-workspace');
 IF (result->>'diagnosed')::int<>1 OR (result->>'awaiting_verified_recovery')::int<>1
 OR NOT EXISTS(SELECT FROM sal_ops.company_task_dependencies WHERE workspace_id=w
  AND task_id=follow_up AND prerequisite_task_id='ceo-recovery-'||failed_job)
 THEN RAISE EXCEPTION 'failure checkpoint/dependency missing: %',result; END IF;
 result:=sal_ops.review_company_recovery('test-workspace');
 IF (result->>'diagnosed')::int<>0 OR (result->>'verified_recoveries')::int<>0
 THEN RAISE EXCEPTION 'work was repeated or falsely closed: %',result; END IF;

 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,state,delivery_tool,attempts)
 VALUES(w,'engineering','ceo-test-different',owner_id,owner_id,'{"source_revision":"0000000000000000000000000000000000000000"}',
  'succeeded','git_revision',1) RETURNING id INTO different_job;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,body,commit_lease)
 VALUES(w,different_job,'engineering','git_revision',artifact,gen_random_uuid());
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,run_id,category,verified_at)
 VALUES(w,different_job,'91100001:1','engineering',clock_timestamp());
 result:=sal_ops.review_company_recovery('test-workspace');
 IF (result->>'verified_recoveries')::int<>0 THEN RAISE EXCEPTION 'different inputs were accepted'; END IF;

 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,state,delivery_tool,attempts)
 VALUES(w,'engineering','ceo-test-accepted',owner_id,owner_id,input_data,'succeeded','git_revision',1) RETURNING id INTO accepted_job;
 INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,body,commit_lease)
 VALUES(w,accepted_job,'engineering','git_revision',artifact||jsonb_build_object('recorded_evidence',input_data),gen_random_uuid());
 result:=sal_ops.review_company_recovery('test-workspace');
 IF (result->>'verified_recoveries')::int<>0 THEN RAISE EXCEPTION 'unverified output was accepted'; END IF;
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,run_id,category,verified_at)
 VALUES(w,accepted_job,'91100002:1','engineering',clock_timestamp());
 result:=sal_ops.review_company_recovery('test-workspace');
 IF (result->>'verified_recoveries')::int<>1 OR NOT EXISTS(
  SELECT FROM sal_ops.company_task_checkpoints WHERE workspace_id=w AND task_id=follow_up
   AND stage='recovery_validation' AND source_job_id=accepted_job)
 THEN RAISE EXCEPTION 'matching verified recovery missing: %',result; END IF;
 IF NOT EXISTS(SELECT FROM sal_ops.run_reports WHERE workspace_id=w
   AND source='database_cron' AND run_id LIKE 'company-recovery-%'
   AND summary->>'verified_recoveries'='1')
 THEN RAISE EXCEPTION 'verified recovery report missing'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.review_company_recovery(text)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.review_company_recovery(text)','EXECUTE')
 OR has_table_privilege('sal_hourly_worker','sal_ops.company_task_checkpoints','SELECT')
 THEN RAISE EXCEPTION 'worker or public access to recovery administration'; END IF;
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 IF sal_ops.review_company_recovery('test-workspace')->>'status'<>'blocked'
 THEN RAISE EXCEPTION 'emergency stop ignored'; END IF;
END $$;
