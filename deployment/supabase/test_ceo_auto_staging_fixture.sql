-- Run after the CEO brief/delegation integration fixture. Verify default-off
-- and that enabling the policy requires a newer approved brief.
DO $$ BEGIN
 IF has_function_privilege('sal_hourly_worker','public.sal_set_ceo_staging(text,boolean)','EXECUTE')
 OR has_function_privilege('sal_hourly_worker','sal_ops.propose_ceo_delegation_for_actor(uuid,uuid,uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.stage_ceo_delegations()','EXECUTE')
 OR has_table_privilege('sal_hourly_worker','sal_ops.ceo_staging_policies','SELECT')
 THEN RAISE EXCEPTION 'staging grants too broad'; END IF;
END $$;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.stage_ceo_delegations()<>0 THEN RAISE EXCEPTION 'default policy enabled'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002',false);
DO $$ BEGIN
 BEGIN
  PERFORM public.sal_set_ceo_staging('test-workspace',true);
  RAISE EXCEPTION 'viewer enabled staging';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END $$;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
SELECT public.sal_set_ceo_staging('test-workspace',true);
RESET ROLE;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.stage_ceo_delegations()<>0 THEN RAISE EXCEPTION 'old brief enabled retroactively'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET ROLE authenticated;
SELECT public.sal_job_command('test-workspace','approve',jsonb_build_object('id',
 public.sal_submit_evidence_job('test-workspace','ceo','ceo-ci-auto-stage-brief','{"snapshot":"workspace"}')));
RESET ROLE;
