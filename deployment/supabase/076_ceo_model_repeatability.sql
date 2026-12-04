BEGIN;

-- Evidence-only objective: detect changes across already verified runs of
-- the same pinned public forecast. This never dispatches or grants work.
CREATE FUNCTION sal_ops.review_model_eval_repeatability(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog SET lock_timeout='250ms' AS $$
DECLARE w uuid; candidate record; report_key text; follow_key text; changed boolean;
 compared int:=0; followups int:=0;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','blocked','compared',0,'followups',0); END IF;

 FOR candidate IN
  WITH receipts AS MATERIALIZED (
   SELECT j.id,j.evidence,d.body->'source_evidence' a,v.run_id,v.verified_at,
    (SELECT min(e.id) FROM sal_ops.job_events e JOIN cron.job_run_details cr
     ON cr.runid::text=e.detail->>'run_id' AND cr.status='succeeded'
     JOIN cron.job c ON c.jobid=cr.jobid AND c.jobname='swapnil-ai-labs-database-evidence-fallback'
     WHERE e.workspace_id=w AND e.job_id=j.id AND e.event='database_scheduled_claim'
      AND e.detail->>'policy_id'=j.service_policy_id::text AND e.detail->>'lease'=d.commit_lease::text
      AND j.request_key='db-cron:'||cr.runid||':model_eval'
      AND v.run_id='9'||lpad(cr.runid::text,18,'0')||':1'
      AND e.recorded_at BETWEEN cr.start_time AND d.stored_at
      AND d.stored_at BETWEEN cr.start_time AND cr.end_time) claim_id
   FROM sal_ops.verified_scheduled_evidence v
   JOIN sal_ops.jobs j ON (j.workspace_id,j.id,j.category)=(v.workspace_id,v.job_id,v.category)
   JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
   WHERE v.workspace_id=w AND v.category='model_eval' AND v.provenance='database_schedule'
    AND v.verified_at>=d.stored_at AND v.verified_at>=statement_timestamp()-interval '30 days'
    AND j.state='succeeded' AND j.delivery_tool='world_bank_forecast' AND d.tool=j.delivery_tool
    AND j.service_policy_id IS NOT NULL AND j.approved_by IS NULL AND d.commit_lease IS NOT NULL
    AND d.body->'recorded_evidence'=j.evidence
   ORDER BY v.verified_at DESC,v.job_id DESC LIMIT 24
  ), pairs AS (
   SELECT c.*,lag(id) OVER same_window previous_id,lag(a) OVER same_window previous_a,
    lag(run_id) OVER same_window previous_run,lag(verified_at) OVER same_window previous_at
   FROM receipts c WHERE claim_id IS NOT NULL
   WINDOW same_window AS (PARTITION BY evidence ORDER BY verified_at,run_id,id)
  )
  SELECT p.* FROM pairs p
  WHERE p.previous_id IS NOT NULL AND p.previous_run<>p.run_id
   AND NOT EXISTS(SELECT FROM sal_ops.run_reports r WHERE r.workspace_id=w AND r.source='database_cron'
    AND r.run_id='ceo-model-repeat:'||p.previous_id||':'||p.id)
  ORDER BY p.verified_at,p.id LIMIT 4
 LOOP
  BEGIN
   IF sal_ops.verify_forecast_task(candidate.a,candidate.evidence) IS DISTINCT FROM true
    OR sal_ops.verify_forecast_task(candidate.previous_a,candidate.evidence) IS DISTINCT FROM true
   THEN CONTINUE; END IF;
  EXCEPTION WHEN data_exception THEN CONTINUE;
  END;
  changed:=(candidate.a->'dataset_sha256',candidate.a->'scores',candidate.a->'lowest_holdout_mae')
   IS DISTINCT FROM
   (candidate.previous_a->'dataset_sha256',candidate.previous_a->'scores',candidate.previous_a->'lowest_holdout_mae');
  report_key:='ceo-model-repeat:'||candidate.previous_id||':'||candidate.id;
  INSERT INTO sal_ops.run_reports(workspace_id,source,run_id,category,status,scope,summary,observed_at,completed_at)
  VALUES(w,'database_cron',report_key,'model_eval',CASE WHEN changed THEN 'partial' ELSE 'success' END,
   'actual_operations',jsonb_build_object('kind','model_benchmark_repeatability','classification',
   CASE WHEN changed THEN 'changed_review_required' ELSE 'stable_in_observed_pair' END,
   'same_pinned_input',candidate.evidence,'prior_job',candidate.previous_id,'current_job',candidate.id,
   'prior_receipt',candidate.previous_run,'current_receipt',candidate.run_id,
   'prior_verified_at',candidate.previous_at,'current_verified_at',candidate.verified_at,
   'dataset_changed',candidate.a->'dataset_sha256' IS DISTINCT FROM candidate.previous_a->'dataset_sha256',
   'prior_dataset_sha256',candidate.previous_a->'dataset_sha256','current_dataset_sha256',candidate.a->'dataset_sha256',
   'prior_scores',candidate.previous_a->'scores','current_scores',candidate.a->'scores',
   'prior_winner',candidate.previous_a->'lowest_holdout_mae','current_winner',candidate.a->'lowest_holdout_mae',
   'scope_note','Two verified runs for one pinned input; does not establish general model reliability or a root cause.'),
   candidate.verified_at,clock_timestamp())
  ON CONFLICT(workspace_id,source,run_id) DO NOTHING;
  IF NOT FOUND THEN CONTINUE; END IF;
  compared:=compared+1;

  IF changed THEN
   follow_key:='ceo-review-forecast-change-'||candidate.id;
   INSERT INTO sal_ops.tasks(workspace_id,task_id,category,title,priority,status,evidence_refs)
   VALUES(w,follow_key,'model_eval','Review change between verified runs of a pinned forecast',
    'P1','pending',jsonb_build_array('run-report:'||report_key,candidate.previous_id::text,candidate.id::text))
   ON CONFLICT DO NOTHING;
   IF FOUND THEN followups:=followups+1; END IF;
  END IF;
 END LOOP;
 RETURN jsonb_build_object('status','evaluated','compared',compared,'followups',followups);
END $$;
REVOKE ALL ON FUNCTION sal_ops.review_model_eval_repeatability(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE OR REPLACE FUNCTION sal_ops.run_company_recovery_and_memory(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE recovery jsonb; refreshed integer; repeatability jsonb;
BEGIN
 recovery:=sal_ops.review_company_recovery(p_slug);
 refreshed:=sal_ops.refresh_verified_company_memory(p_slug);
 -- The optional observer must not undo already completed recovery or memory.
 BEGIN
  repeatability:=sal_ops.review_model_eval_repeatability(p_slug);
 EXCEPTION WHEN OTHERS THEN
  repeatability:=jsonb_build_object('status','partial','compared',0,'followups',0,'sqlstate',SQLSTATE);
 END;
 RETURN jsonb_build_object('recovery',recovery,'memory_categories_updated',refreshed,
   'model_eval_repeatability',repeatability);
END $$;

COMMIT;
