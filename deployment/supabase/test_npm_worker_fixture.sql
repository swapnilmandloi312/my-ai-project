UPDATE sal_ops.job_limits SET attempt_limit=attempts_used+1 WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.agent_profiles VALUES ('competitive_intelligence',ARRAY['first_package','second_package','start','end']) ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
VALUES ('11111111-1111-1111-1111-111111111111','competitive_intelligence',false)
ON CONFLICT (workspace_id,category) DO UPDATE SET paused=false;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
DO $$
DECLARE refs jsonb:='{"first_package":"react","second_package":"preact","start":"2025-01-01","end":"2025-01-07"}';
        j uuid; invalid jsonb;
BEGIN
 j:=public.sal_submit_evidence_job('test-workspace','competitive_intelligence','npm-ci',refs);
 IF j IS DISTINCT FROM public.sal_submit_evidence_job('test-workspace','competitive_intelligence','npm-ci',refs)
 THEN RAISE EXCEPTION 'request replay created another job'; END IF;
 PERFORM set_config('test.npm_job',j::text,false);
 FOR invalid IN SELECT v FROM (VALUES (refs || '{"first_package":"../react"}'),
   (refs || '{"second_package":"react"}'),(refs || '{"start":"2025-02-29"}'),
   (refs || '{"end":"2025-02-08"}'),(refs || '{"extra":true}')) AS cases(v)
 LOOP
  BEGIN
   PERFORM public.sal_submit_evidence_job('test-workspace','competitive_intelligence','npm-invalid',invalid);
   RAISE EXCEPTION 'invalid npm request accepted';
  EXCEPTION WHEN raise_exception THEN
   IF SQLERRM<>'invalid evidence request' THEN RAISE; END IF;
  END;
 END LOOP;
END $$;
RESET ROLE;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ BEGIN
 IF sal_ops.claim_npm_evidence_job() IS NOT NULL THEN RAISE EXCEPTION 'npm approval bypass'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET ROLE authenticated;
DO $$ BEGIN
 IF NOT EXISTS(SELECT FROM jsonb_array_elements(public.sal_pending_evidence_approvals('test-workspace')) e
  WHERE e->>'id'=current_setting('test.npm_job') AND e->>'delivery_tool'='npm_download_comparison'
   AND e->>'scope'='react vs preact · 2025-01-01 to 2025-01-07')
 THEN RAISE EXCEPTION 'npm approval scope missing'; END IF;
 IF jsonb_array_length(public.sal_approve_readonly_evidence_batch(
   'test-workspace',ARRAY[current_setting('test.npm_job')::uuid]))<>1
 THEN RAISE EXCEPTION 'npm batch approval missing'; END IF;
END $$;
RESET ROLE;
