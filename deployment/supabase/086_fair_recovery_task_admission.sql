BEGIN;

-- Generate specific internal evidence work from real terminal failures and
-- missing category evidence. This supervisor cannot approve or execute a job.
CREATE OR REPLACE FUNCTION sal_ops.plan_company_work(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; stamp timestamptz:=clock_timestamp(); payload jsonb; added int; stopped boolean;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 SELECT l.stopped INTO STRICT stopped FROM sal_ops.job_limits l WHERE workspace_id=w FOR UPDATE;
 IF stopped THEN RETURN jsonb_build_object('status','blocked','new_tasks',0); END IF;

 WITH candidates AS (
  SELECT 'ceo-recovery-'||j.id task_id,j.category,
    'Diagnose terminal '||j.delivery_tool||' failure and validate recovery' title,
    'P0' priority,jsonb_build_array(j.id::text) refs,j.updated_at ordering
  FROM sal_ops.jobs j WHERE j.workspace_id=w AND j.state='failed' AND j.delivery_tool IS NOT NULL
  UNION ALL
  SELECT 'ceo-evidence-gap-'||a.category,a.category,v.title,'P1',
    jsonb_build_array('production-evidence-gap:'||a.category),NULL::timestamptz
  FROM sal_ops.agent_controls a
  JOIN (VALUES
    ('customer_success','Verify customer-success aggregate source and document approved intake'),
    ('support_ops','Verify support SLA aggregate source and document approved intake'),
    ('marketing_analytics','Identify a read-only analytics evidence source and verify its access scope'),
    ('model_eval','Run the authorized forecast benchmark and review holdout error'),
    ('product','Validate the product opportunity snapshot against available workspace evidence')
  ) v(category,title) ON v.category=a.category
  WHERE a.workspace_id=w AND NOT EXISTS (
   SELECT FROM sal_ops.agent_deliverables d WHERE d.workspace_id=w AND d.category=a.category
  )
 ), selected AS (
  SELECT * FROM candidates c WHERE NOT EXISTS (
    SELECT FROM sal_ops.tasks t WHERE t.workspace_id=w AND t.task_id=c.task_id)
  -- Drain the oldest unplanned failure first within its priority class.
  ORDER BY priority,ordering ASC NULLS LAST,task_id
  LIMIT greatest(0,least(4,40-(SELECT count(*) FROM sal_ops.tasks
    WHERE workspace_id=w AND task_id LIKE 'ceo-%' AND status IN ('pending','in_progress','blocked'))))
 )
 INSERT INTO sal_ops.tasks(workspace_id,task_id,category,title,priority,status,evidence_refs)
 SELECT w,task_id,category,title,priority,'pending',refs FROM selected
 ON CONFLICT(workspace_id,task_id) DO NOTHING;
 GET DIAGNOSTICS added=ROW_COUNT;
 payload:=jsonb_build_object('kind','company_work_planning','new_tasks',added,
  'pending_planner_tasks',(SELECT count(*) FROM sal_ops.tasks WHERE workspace_id=w AND task_id LIKE 'ceo-%' AND status='pending'),
  'observed_at',stamp);
 INSERT INTO sal_ops.run_reports(workspace_id,source,run_id,category,status,scope,summary,observed_at,completed_at)
 VALUES(w,'database_cron','company-planning-'||to_char(stamp AT TIME ZONE 'UTC','YYYYMMDD-HH24'),
  NULL,'success','actual_operations',payload,stamp,stamp)
 ON CONFLICT(workspace_id,source,run_id) DO UPDATE
 SET summary=excluded.summary||jsonb_build_object('new_tasks',
  (sal_ops.run_reports.summary->>'new_tasks')::int+added),observed_at=excluded.observed_at,completed_at=excluded.completed_at;
 RETURN payload;
END $$;
REVOKE ALL ON FUNCTION sal_ops.plan_company_work(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
