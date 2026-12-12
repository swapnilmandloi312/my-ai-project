-- Isolated workspace with one free planning slot and sustained P0 arrivals.
\if :{?check_concurrent_admission}
DO $$
DECLARE w uuid;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug='recovery-admission-fixture';
 IF (SELECT count(*) FROM sal_ops.tasks WHERE workspace_id=w AND status='pending')<>40
 OR (SELECT count(*) FROM sal_ops.tasks WHERE workspace_id=w AND task_id LIKE 'ceo-recovery-%')<>1
 OR NOT EXISTS (SELECT FROM sal_ops.tasks t JOIN sal_ops.jobs j ON j.workspace_id=t.workspace_id
   AND t.task_id='ceo-recovery-'||j.id WHERE t.workspace_id=w AND j.request_key='oldest-failure')
 OR (SELECT attempts_used FROM sal_ops.job_limits WHERE workspace_id=w)<>0
 OR EXISTS (SELECT FROM sal_ops.service_rolling_attempts WHERE workspace_id=w)
 OR (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND state='failed')<>6
 OR (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w)<>6
 THEN RAISE EXCEPTION 'concurrent planner exceeded capacity or altered execution state'; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.plan_company_work(text)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.plan_company_work(text)','EXECUTE')
 THEN RAISE EXCEPTION 'planner privilege widened'; END IF;
END $$;
\else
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

END $$;
\if :{?concurrent_admission}
COMMIT;
\else
DO $$
DECLARE
 w uuid;
 oldest uuid;
 selected jsonb;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug='recovery-admission-fixture';
 SELECT id INTO STRICT oldest FROM sal_ops.jobs WHERE workspace_id=w AND request_key='oldest-failure';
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
\endif
\endif
