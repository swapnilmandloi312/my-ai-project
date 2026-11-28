SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',false);
SELECT public.sal_record_company_memory('test-workspace','outreach.gmail-evidence.2026-11-28',0,
 '{"threads_with_sent_label":9,"private_note":"must never be in overview"}','Gmail fixture');
DO $$ DECLARE b jsonb:=public.sal_business_overview('test-workspace'); BEGIN
 IF b->'outreach' IS DISTINCT FROM '{"snapshot_date":"2026-11-28","verified_sent_threads":9,"delivery_confirmed":null,"conversion_confirmed":null}'::jsonb
 OR b->'revenue' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'aggregate projection mismatch'; END IF;
 BEGIN
  PERFORM public.sal_business_overview('other-workspace');
  RAISE EXCEPTION 'overview crossed workspace';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002',false);
DO $$ BEGIN
 BEGIN
  PERFORM public.sal_business_overview('test-workspace');
  RAISE EXCEPTION 'viewer saw commercial overview';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
