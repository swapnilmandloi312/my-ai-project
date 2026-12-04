-- Aligned to disposable analyst/CEO integration fixtures; no production rows.
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 outcome jsonb;
BEGIN
 IF has_function_privilege('sal_hourly_worker','sal_ops.review_model_eval_repeatability(text)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.review_model_eval_repeatability(text)','EXECUTE')
 OR has_function_privilege('anon','sal_ops.review_model_eval_repeatability(text)','EXECUTE')
 THEN RAISE EXCEPTION 'repeatability hook escaped administrator boundary'; END IF;

 -- Fixture cron ticks occur within one transaction; its default event time is
 -- the transaction start. Set the fixture receipt's claim clock to the tick.
 UPDATE sal_ops.job_events e SET recorded_at=cr.start_time
 FROM cron.job_run_details cr
 WHERE e.workspace_id=w AND e.event='database_scheduled_claim'
  AND e.detail->>'run_id'=cr.runid::text AND e.recorded_at<cr.start_time;
 outcome:=sal_ops.run_company_recovery_and_memory('test-workspace')->'model_eval_repeatability';
 IF outcome->>'compared'<>'1' OR outcome->>'followups'<>'0'
 THEN RAISE EXCEPTION 'stable pair did not produce one checkpoint and zero work: %',outcome; END IF;
 IF NOT EXISTS (SELECT FROM sal_ops.run_reports WHERE workspace_id=w AND category='model_eval'
  AND summary->>'classification'='stable_in_observed_pair' AND summary->>'prior_receipt'<>summary->>'current_receipt')
 THEN RAISE EXCEPTION 'stable checkpoint is missing independent receipt identities'; END IF;

 -- A source revision in the same authorized pinned window goes through
 -- the ordinary disposable scheduler, lease and independent verifier.
 PERFORM set_config('sal_test.forecast_revision','revised',true);
 UPDATE sal_ops.service_evidence_policies p
 SET next_due=clock_timestamp()-interval '1 minute',remaining=1
 FROM sal_ops.jobs t WHERE p.workspace_id=w AND t.workspace_id=w AND p.template_id=t.id
  AND t.request_key='fixture-analysis-model_eval';
 INSERT INTO cron.job_run_details
 VALUES(5,323,'running',pg_backend_pid(),session_user,clock_timestamp(),NULL);
 IF sal_ops.run_database_evidence_fallback('test-workspace')<>1
 THEN RAISE EXCEPTION 'fixture source revision did not run'; END IF;
 UPDATE cron.job_run_details SET status='succeeded',end_time=clock_timestamp() WHERE runid=323;
 UPDATE sal_ops.job_events e SET recorded_at=cr.start_time
 FROM cron.job_run_details cr
 WHERE e.workspace_id=w AND e.event='database_scheduled_claim'
  AND e.detail->>'run_id'=cr.runid::text AND cr.runid=323 AND e.recorded_at<cr.start_time;
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 IF sal_ops.review_model_eval_repeatability('test-workspace')->>'status'<>'blocked'
 THEN RAISE EXCEPTION 'stop did not block repeatability review'; END IF;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 IF (sal_ops.review_model_eval_repeatability('test-workspace')->>'compared')::int<>0
 THEN RAISE EXCEPTION 'unverified changed forecast created a decision'; END IF;
 IF sal_ops.verify_database_evidence_fallback('test-workspace')<>1
 THEN RAISE EXCEPTION 'fixture source revision did not independently verify'; END IF;

 outcome:=sal_ops.run_company_recovery_and_memory('test-workspace')->'model_eval_repeatability';
 IF outcome->>'compared'<>'1' OR outcome->>'followups'<>'1'
 THEN RAISE EXCEPTION 'validated change needed exactly one review: %',outcome; END IF;
 IF NOT EXISTS(SELECT FROM sal_ops.run_reports r JOIN sal_ops.tasks t
  ON t.workspace_id=r.workspace_id AND t.evidence_refs @> jsonb_build_array('run-report:'||r.run_id)
  WHERE r.workspace_id=w AND r.status='partial' AND r.summary->>'classification'='changed_review_required'
   AND r.summary->>'dataset_changed'='true' AND t.task_id LIKE 'ceo-review-forecast-change-%' AND t.status='pending')
 THEN RAISE EXCEPTION 'change report or linked pending review task missing'; END IF;
 outcome:=sal_ops.run_company_recovery_and_memory('test-workspace')->'model_eval_repeatability';
 IF outcome->>'compared'<>'0' OR outcome->>'followups'<>'0'
 THEN RAISE EXCEPTION 'repeatability hook replayed existing work: %',outcome; END IF;
END $$;
-- This forced optional observer failure is inside the same disposable test.
CREATE OR REPLACE FUNCTION sal_ops.review_model_eval_repeatability(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='fixture opaque observer error';
END $$;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111'; result jsonb;
BEGIN
 DELETE FROM sal_ops.verified_company_memory WHERE workspace_id=w;
 result:=sal_ops.run_company_recovery_and_memory('test-workspace');
 IF result#>>'{recovery,status}' IS DISTINCT FROM 'evaluated'
  OR coalesce((result->>'memory_categories_updated')::int,0)<=0
  OR result#>>'{model_eval_repeatability,status}' IS DISTINCT FROM 'partial'
  OR result#>>'{model_eval_repeatability,sqlstate}' IS DISTINCT FROM '22023'
  OR result::text LIKE '%fixture opaque observer error%'
  OR NOT EXISTS(SELECT FROM sal_ops.verified_company_memory WHERE workspace_id=w AND category='model_eval')
 THEN RAISE EXCEPTION 'optional observer failure degraded core recovery/memory or leaked message'; END IF;
END $$;
ROLLBACK;
