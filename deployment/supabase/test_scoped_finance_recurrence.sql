BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 actor constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 cat text; template uuid; policy uuid; done_job uuid; original jsonb; n int:=0;
BEGIN
 IF has_function_privilege('sal_hourly_worker','sal_ops.scheduled_finance_snapshot(uuid,text)','execute')
 OR has_function_privilege('authenticated','sal_ops.scheduled_finance_pinned(uuid,text,uuid)','execute')
 OR sal_ops.service_evidence_template_supported('ceo','workspace_operations','{"snapshot":"workspace"}')
 OR sal_ops.service_evidence_template_supported('finance','workspace_operations','{"snapshot":"foreign"}')
 THEN RAISE EXCEPTION 'scope widened'; END IF;
 UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+4 WHERE workspace_id=w;
 DELETE FROM sal_ops.activation_envelopes WHERE workspace_id=w;
 INSERT INTO sal_ops.activation_envelopes(workspace_id,eligible_categories,expires_at,max_total_attempts)
 VALUES(w,ARRAY['finance','finance_ops'],clock_timestamp()+interval '7 hours',100);
 UPDATE sal_ops.service_renewal_policies SET eligible_categories=ARRAY['finance','finance_ops'],
 authorized_until=clock_timestamp()+interval '7 hours',not_before=now()-interval '1 minute' WHERE workspace_id=w;
 INSERT INTO cron.job VALUES(905,'swapnil-ai-labs-database-evidence-fallback',true);
 UPDATE sal_ops.spend_limits SET cap_microusd=750 WHERE workspace_id<>w;
 FOREACH cat IN ARRAY ARRAY['finance','finance_ops'] LOOP
  n:=n+1;
  INSERT INTO sal_ops.agent_profiles VALUES(cat,ARRAY['snapshot']);
  INSERT INTO sal_ops.agent_controls(workspace_id,category,paused) VALUES(w,cat,false);
  INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
  VALUES(w,cat,cat||'-template',actor,actor,'{"snapshot":"workspace"}','workspace_operations','succeeded') RETURNING id INTO template;
  INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,commit_lease,body)
  SELECT workspace_id,id,category,delivery_tool,gen_random_uuid(),
   jsonb_build_object('category',category,'tool',delivery_tool,'kind','evidence_review','requires_review',true,'recorded_evidence',evidence)
  FROM sal_ops.jobs WHERE id=template;
  policy:=sal_ops.grant_service_evidence('test-workspace',template,6,2);
  UPDATE sal_ops.service_evidence_policies SET controller_grant=true WHERE id=policy;
  INSERT INTO cron.job_run_details VALUES(905,98500+n,'running',pg_backend_pid(),session_user,now()-interval '1 second',NULL);
  IF sal_ops.run_database_evidence_fallback('test-workspace')<>0 THEN RAISE EXCEPTION 'missing enrollment accepted'; END IF;
  INSERT INTO sal_ops.service_scope_enrollments VALUES(w,cat,template,'workspace_operations','{"snapshot":"workspace"}',
    now()+interval '7 hours',now(),session_user,'fixture-only');
  IF sal_ops.run_database_evidence_fallback('test-workspace')<>1 THEN RAISE EXCEPTION 'scoped dispatch failed %',cat; END IF;
  SELECT job_id,body INTO STRICT done_job,original FROM sal_ops.agent_deliverables d
   JOIN sal_ops.jobs j ON j.id=d.job_id WHERE j.service_policy_id=policy;
  IF cat='finance' AND original->'source_evidence'->>'cap_microusd' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'neighbor ledger'; END IF;
  UPDATE cron.job_run_details SET status='succeeded',end_time=clock_timestamp() WHERE jobid=905 AND status='running';
  UPDATE sal_ops.agent_deliverables SET body=jsonb_set(body,'{source_evidence}','{}') WHERE job_id=done_job;
  IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN RAISE EXCEPTION 'tamper accepted'; END IF;
  UPDATE sal_ops.agent_deliverables SET body=original WHERE job_id=done_job;
  IF sal_ops.verify_database_evidence_fallback('test-workspace')<>1 THEN RAISE EXCEPTION 'missing valid receipt %',cat; END IF;
  IF sal_ops.verify_database_evidence_fallback('test-workspace')<>0 THEN RAISE EXCEPTION 'replay'; END IF;
 END LOOP;
END $$;
ROLLBACK;
