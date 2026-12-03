BEGIN;

DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 owner_id constant uuid:='aaaaaaaa-0000-0000-0000-000000000001';
 old_job uuid; new_job uuid; result jsonb;
BEGIN
 INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES('verified_memory_fixture',ARRAY['source_revision']) ON CONFLICT DO NOTHING;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,evidence,state,delivery_tool,attempts)
 VALUES(w,'verified_memory_fixture','memory-test-old',owner_id,'{}','succeeded','git_revision',1) RETURNING id INTO old_job;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,evidence,state,delivery_tool,attempts)
 VALUES(w,'verified_memory_fixture','memory-test-new',owner_id,'{}','succeeded','git_revision',1) RETURNING id INTO new_job;
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,run_id,category,verified_at)
 VALUES(w,old_job,'91200001:1','verified_memory_fixture',clock_timestamp()-interval '4 days');
 IF sal_ops.refresh_verified_company_memory('test-workspace')<1 THEN
  RAISE EXCEPTION 'expected a verified receipt to be recorded';
 END IF;
 PERFORM set_config('request.jwt.claim.sub',owner_id::text,true);
 result:=public.sal_read_verified_company_memory('test-workspace');
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(result) m
  WHERE m->>'source_job_id'=old_job::text AND m->'stale'='true'::jsonb)
 THEN RAISE EXCEPTION 'stale receipt missing or mislabeled: %',result; END IF;
 IF sal_ops.refresh_verified_company_memory('test-workspace')<>0 THEN
  RAISE EXCEPTION 'duplicate refresh changed memory';
 END IF;
 IF EXISTS(SELECT FROM sal_ops.verified_company_memory WHERE source_job_id=new_job) THEN
  RAISE EXCEPTION 'saved unverified job';
 END IF;
 UPDATE sal_ops.job_limits SET stopped=true WHERE workspace_id=w;
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,run_id,category)
 VALUES(w,new_job,'91200002:1','verified_memory_fixture');
 IF sal_ops.refresh_verified_company_memory('test-workspace')<>0 THEN
  RAISE EXCEPTION 'emergency stop did not block refresh';
 END IF;
 UPDATE sal_ops.job_limits SET stopped=false WHERE workspace_id=w;
 IF (sal_ops.run_company_recovery_and_memory('test-workspace')->>'memory_categories_updated')::int<>1 THEN
  RAISE EXCEPTION 'expected a newer receipt to advance memory';
 END IF;
 result:=public.sal_read_verified_company_memory('test-workspace');
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(result) m
  WHERE m->>'source_job_id'=new_job::text AND m->'stale'='false'::jsonb)
 THEN RAISE EXCEPTION 'new verified receipt missing or mislabeled: %',result; END IF;
 BEGIN
  PERFORM public.sal_read_verified_company_memory('other-workspace');
  RAISE EXCEPTION 'cross-workspace memory exposed';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 IF has_function_privilege('sal_hourly_worker','sal_ops.refresh_verified_company_memory(text)','EXECUTE')
 OR has_function_privilege('sal_hourly_worker','public.sal_read_verified_company_memory(text)','EXECUTE')
 OR has_table_privilege('authenticated','sal_ops.verified_company_memory','SELECT') THEN
  RAISE EXCEPTION 'direct or worker memory access granted';
 END IF;
END $$;

ROLLBACK;
