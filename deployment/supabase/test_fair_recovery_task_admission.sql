-- Isolated workspace with one free planning slot and sustained P0 arrivals.
BEGIN;
DO $$
DECLARE
 w uuid := gen_random_uuid();
 oldest uuid;
 selected jsonb;
 actor uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
BEGIN
 INSERT INTO sal_ops.workspaces(id,slug) VALUES(w,'recovery-admission-fixture');
 INSERT INTO sal_ops.job_limits(workspace_id,stopped) VALUES(w,false);
 INSERT INTO sal_ops.tasks(workspace_id,task_id,category,title,priority,status,evidence_refs)
 SELECT w,'ceo-existing-'||i,'engineering','Existing task','P0','pending','[]'::jsonb
 FROM generate_series(1,39) i;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,state,delivery_tool,attempts,updated_at)
 VALUES(w,'engineering','oldest-failure',actor,actor,'{}','failed','git_revision',3,now()-interval '2 days')
 RETURNING id INTO oldest;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,state,delivery_tool,attempts,updated_at)
 SELECT w,'engineering','newer-failure-'||i,actor,actor,'{}','failed','git_revision',3,now()-interval '1 day'
 FROM generate_series(1,5) i;

 selected:=sal_ops.plan_company_work('recovery-admission-fixture');
 IF selected->>'new_tasks' IS DISTINCT FROM '1' OR NOT EXISTS (
   SELECT FROM sal_ops.tasks WHERE workspace_id=w AND task_id='ceo-recovery-'||oldest
 ) THEN RAISE EXCEPTION 'oldest P0 failure lost the final planning slot: %',selected; END IF;
 IF sal_ops.plan_company_work('recovery-admission-fixture')->>'new_tasks' IS DISTINCT FROM '0'
 THEN RAISE EXCEPTION 'repeat planning exceeded the backlog limit'; END IF;

 UPDATE sal_ops.tasks SET status='completed' WHERE workspace_id=w AND task_id='ceo-recovery-'||oldest;
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 IF sal_ops.plan_company_work('recovery-admission-fixture')->>'status' IS DISTINCT FROM 'blocked'
 THEN RAISE EXCEPTION 'planner ignored emergency stop'; END IF;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 IF sal_ops.plan_company_work('recovery-admission-fixture')->>'new_tasks' IS DISTINCT FROM '1'
 THEN RAISE EXCEPTION 'planner failed to reuse available capacity'; END IF;
 IF (SELECT count(*) FROM sal_ops.tasks WHERE workspace_id=w AND task_id LIKE 'ceo-recovery-%')<>2
 THEN RAISE EXCEPTION 'duplicate or skipped recovery task'; END IF;
END $$;
ROLLBACK;
