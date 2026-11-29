UPDATE sal_ops.job_limits SET attempt_limit=attempts_used+1
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.agent_profiles VALUES ('model_eval',ARRAY['country','indicator','start_year','end_year'])
ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES ('11111111-1111-1111-1111-111111111111','model_eval',false)
ON CONFLICT (workspace_id,category) DO UPDATE SET paused=false;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$
DECLARE refs jsonb:='{"country":"IND","indicator":"SP.POP.TOTL","start_year":2013,"end_year":2022}';
        j uuid;
        invalid jsonb;
BEGIN
 j:=public.sal_submit_evidence_job('test-workspace','model_eval','data-forecast-ci',refs);
 IF j IS DISTINCT FROM public.sal_submit_evidence_job('test-workspace','model_eval','data-forecast-ci',refs)
 THEN RAISE EXCEPTION 'request replay created another job'; END IF;
 PERFORM set_config('test.forecast_job',j::text,false);
 FOR invalid IN SELECT v FROM (VALUES
   (refs || '{"country":"../"}'),
   (refs || '{"indicator":"bad"}'),
   (refs || '{"start_year":1980}'),
   (refs || '{"start_year":2019}'),
   (refs || '{"end_year":"2022"}'),
   (refs || '{"extra":true}')
 ) AS cases(v)
 LOOP
  BEGIN
   PERFORM public.sal_submit_evidence_job('test-workspace','model_eval','data-forecast-invalid',invalid);
   RAISE EXCEPTION 'invalid market request accepted';
  EXCEPTION WHEN raise_exception THEN
   IF SQLERRM<>'invalid evidence request' THEN RAISE; END IF;
  END;
 END LOOP;
END $$;
RESET ROLE;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_world_bank_forecast_job() IS NOT NULL THEN RAISE EXCEPTION 'approval bypass'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

SET ROLE authenticated;
DO $$ BEGIN
 IF NOT EXISTS(
  SELECT FROM jsonb_array_elements(public.sal_pending_evidence_approvals('test-workspace')) AS e
  WHERE e->>'id'=current_setting('test.forecast_job') AND e->>'delivery_tool'='world_bank_forecast'
    AND e->>'scope'='Forecast benchmark · IND · SP.POP.TOTL · 2013–2022'
 ) THEN RAISE EXCEPTION 'founder approval list lost Model Evaluation scope'; END IF;
 IF jsonb_array_length(public.sal_approve_readonly_evidence_batch(
  'test-workspace',ARRAY[current_setting('test.forecast_job')::uuid]
 ))<>1 THEN RAISE EXCEPTION 'Model Evaluation missing from batch approval'; END IF;
END $$;
RESET ROLE;
