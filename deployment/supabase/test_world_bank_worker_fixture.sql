UPDATE sal_ops.job_limits SET attempt_limit=attempts_used+1
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.agent_profiles VALUES ('market_research',ARRAY['country','indicator','start_year','end_year'])
ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES ('11111111-1111-1111-1111-111111111111','market_research',false)
ON CONFLICT (workspace_id,category) DO UPDATE SET paused=false;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$
DECLARE refs jsonb:='{"country":"IND","indicator":"SP.POP.TOTL","start_year":2021,"end_year":2023}';
        j uuid;
        invalid jsonb;
BEGIN
 j:=public.sal_submit_evidence_job('test-workspace','market_research','world-bank-ci',refs);
 IF j IS DISTINCT FROM public.sal_submit_evidence_job('test-workspace','market_research','world-bank-ci',refs)
 THEN RAISE EXCEPTION 'request replay created another job'; END IF;
 PERFORM set_config('test.market_job',j::text,false);
 FOR invalid IN SELECT v FROM (VALUES
   (refs || '{"country":"../"}'),
   (refs || '{"indicator":"bad"}'),
   (refs || '{"start_year":1980}'),
   (refs || '{"end_year":"2023"}'),
   (refs || '{"extra":true}')
 ) AS cases(v)
 LOOP
  BEGIN
   PERFORM public.sal_submit_evidence_job('test-workspace','market_research','world-bank-invalid',invalid);
   RAISE EXCEPTION 'invalid market request accepted';
  EXCEPTION WHEN raise_exception THEN
   IF SQLERRM<>'invalid evidence request' THEN RAISE; END IF;
  END;
 END LOOP;
END $$;
RESET ROLE;

SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_world_bank_evidence_job() IS NOT NULL THEN RAISE EXCEPTION 'approval bypass'; END IF;
END $$;
RESET SESSION AUTHORIZATION;

SET ROLE authenticated;
DO $$ BEGIN
 IF NOT EXISTS(
  SELECT FROM jsonb_array_elements(public.sal_pending_evidence_approvals('test-workspace')) AS e
  WHERE e->>'id'=current_setting('test.market_job') AND e->>'delivery_tool'='world_bank_indicator'
    AND e->>'scope'='IND · SP.POP.TOTL · 2021–2023'
 ) THEN RAISE EXCEPTION 'founder approval list lost Market Research scope'; END IF;
 IF jsonb_array_length(public.sal_approve_readonly_evidence_batch(
  'test-workspace',ARRAY[current_setting('test.market_job')::uuid]
 ))<>1 THEN RAISE EXCEPTION 'Market Research missing from batch approval'; END IF;
END $$;
RESET ROLE;
