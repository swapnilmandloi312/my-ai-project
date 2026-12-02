BEGIN;

CREATE FUNCTION sal_ops.revisit_customer_source_tasks(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; snapshot date; changed int;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','stopped','changed_tasks',0); END IF;
 SELECT max(observed_on) INTO snapshot FROM sal_ops.customer_registry_snapshots WHERE workspace_id=w;
 WITH updates AS (
  UPDATE sal_ops.tasks SET status=CASE WHEN snapshot>=current_date-31 THEN 'pending' ELSE 'blocked' END,
   revision=revision+1,updated_at=clock_timestamp(),
   evidence_refs=evidence_refs||jsonb_build_array(coalesce('registry-snapshot:'||snapshot,'registry-source-unavailable'))
  WHERE workspace_id=w AND task_id IN ('ceo-evidence-gap-customer_success','ceo-evidence-gap-support_ops')
   AND ((status='blocked' AND snapshot>=current_date-31)
     OR (status='pending' AND (snapshot IS NULL OR snapshot<current_date-31)))
  RETURNING task_id,status
 )
 INSERT INTO sal_ops.job_events(workspace_id,event,detail)
 SELECT w,'customer_source_task_revisited',jsonb_build_object('task_id',task_id,'state',status,'observed_on',snapshot) FROM updates;
 GET DIAGNOSTICS changed=ROW_COUNT;
 RETURN jsonb_build_object('status',CASE WHEN snapshot>=current_date-31 THEN 'source_available' ELSE 'source_unavailable' END,
  'changed_tasks',changed);
END $$;
REVOKE ALL ON FUNCTION sal_ops.revisit_customer_source_tasks(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

COMMIT;
