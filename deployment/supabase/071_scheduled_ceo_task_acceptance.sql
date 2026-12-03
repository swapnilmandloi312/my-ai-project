-- Independently verified standing-policy forecasts can close the existing CEO
-- Model Evaluation task. This does not stage, authorize, or execute new jobs.
BEGIN;
CREATE OR REPLACE FUNCTION sal_ops.reconcile_company_task_outputs(p_slug text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE w uuid; r record; a jsonb; expected jsonb; verified boolean; completed int:=0;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('completed',0,'status','blocked'); END IF;
 FOR r IN
  SELECT t.task_id,t.category,j.id,j.evidence,d.body,d.stored_at,v.run_id AS scheduled_run_id
  FROM sal_ops.tasks t JOIN sal_ops.jobs j ON (j.workspace_id,j.category)=(t.workspace_id,t.category)
  JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
  LEFT JOIN sal_ops.verified_scheduled_evidence v
   ON (v.workspace_id,v.job_id,v.category)=(d.workspace_id,d.job_id,d.category)
   AND v.provenance='database_schedule' AND v.verified_at>=d.stored_at
  WHERE t.workspace_id=w AND t.status IN ('pending','in_progress')
   AND t.task_id IN ('ceo-evidence-gap-model_eval','ceo-evidence-gap-product')
   AND t.task_id='ceo-evidence-gap-'||j.category
   AND j.state='succeeded' AND d.commit_lease IS NOT NULL
   AND d.body->'recorded_evidence'=j.evidence AND d.stored_at>=t.updated_at
   AND (
    (j.approved_by IS NOT NULL AND j.service_policy_id IS NULL AND EXISTS(
     SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w AND e.job_id=j.id AND e.event='succeeded'))
    OR
    (j.category='model_eval' AND j.delivery_tool='world_bank_forecast' AND d.tool=j.delivery_tool
     AND j.service_policy_id IS NOT NULL AND j.approved_by IS NULL AND v.run_id IS NOT NULL
     AND EXISTS (
      SELECT FROM sal_ops.job_events e
      WHERE e.workspace_id=w AND e.job_id=j.id AND e.event='database_scheduled_claim'
       AND e.detail->>'policy_id'=j.service_policy_id::text
       AND e.detail->>'lease'=d.commit_lease::text
       AND v.run_id='9'||lpad(e.detail->>'run_id',18,'0')||':1'
     )
    )
   )
  ORDER BY d.stored_at,j.id LIMIT 8
 LOOP
  a:=r.body->'source_evidence';
  BEGIN
   IF r.category='model_eval' THEN
    verified:=sal_ops.verify_forecast_task(a,r.evidence);
    expected:=jsonb_build_object('method','independent PostgreSQL regression and holdout recomputation',
     'winner',a->>'lowest_holdout_mae','scores',a->'scores','source_url',a->>'source_url',
     'provenance',CASE WHEN r.scheduled_run_id IS NULL THEN 'founder_approved_job' ELSE 'database_schedule' END,
     'scheduled_run_id',r.scheduled_run_id);
   ELSE
    SELECT coalesce(jsonb_agg(category ORDER BY category),'[]'::jsonb) INTO expected
    FROM (
     SELECT DISTINCT q.category
     FROM sal_ops.jobs q JOIN sal_ops.agent_deliverables d2 ON (q.workspace_id,q.id)=(d2.workspace_id,d2.job_id)
     WHERE q.workspace_id=w AND q.approved_by IS NOT NULL AND d2.stored_at<=(a->>'observed_at')::timestamptz
      AND EXISTS(SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w AND e.job_id=q.id
        AND e.event='succeeded' AND e.recorded_at<=(a->>'observed_at')::timestamptz)
    ) categories;
    verified:=a->>'kind'='product_production_readiness' AND a->'verified_categories'=expected
     AND a->'verified_category_count'=to_jsonb(jsonb_array_length(expected))
     AND a->>'customer_adoption_status'='unmeasured'
     AND (a->>'observed_at')::timestamptz<=r.stored_at;
    expected:=jsonb_build_object('method','independent historical production category reconciliation',
     'verified_categories',expected,'customer_adoption_status','unmeasured');
   END IF;
  EXCEPTION WHEN data_exception THEN verified:=false;
  END;
  IF NOT coalesce(verified,false) THEN CONTINUE; END IF;
  -- The scan can contain multiple valid deliveries for the same task, and
  -- another writer may have updated the task after the scan began.
  PERFORM 1 FROM sal_ops.tasks current_task
  WHERE current_task.workspace_id=w AND current_task.task_id=r.task_id
   AND current_task.status IN ('pending','in_progress') AND current_task.updated_at<=r.stored_at
  FOR UPDATE;
  IF NOT FOUND THEN CONTINUE; END IF;
  INSERT INTO sal_ops.company_task_reviews(workspace_id,task_id,job_id,summary)
  VALUES(w,r.task_id,r.id,expected) ON CONFLICT DO NOTHING;
  IF NOT FOUND THEN CONTINUE; END IF;
  UPDATE sal_ops.tasks SET status='completed',revision=revision+1,updated_at=clock_timestamp(),
   evidence_refs=evidence_refs||jsonb_build_array(r.id::text)
  WHERE workspace_id=w AND task_id=r.task_id AND status IN ('pending','in_progress')
   AND updated_at<=r.stored_at;
  IF NOT FOUND THEN RAISE EXCEPTION 'locked task state changed during reconciliation'; END IF;
  completed:=completed+1;
 END LOOP;
 RETURN jsonb_build_object('completed',completed,'status','evaluated');
END $function$;
COMMIT;
