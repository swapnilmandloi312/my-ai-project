BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',true);
DO $$ DECLARE i jsonb; r jsonb; BEGIN
 IF public.sal_customer_registry_status('test-workspace')->>'source_status'<>'unavailable'
 THEN RAISE EXCEPTION 'unconnected registry reported a value'; END IF;
 BEGIN
  PERFORM public.sal_ingest_customer_registry('test-workspace',current_date,'test-source',false,'[]');
  RAISE EXCEPTION 'unconfirmed empty source accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 r:=public.sal_ingest_customer_registry('test-workspace',current_date-1,'test-source',true,'[]');
 IF r->>'registered_accounts'<>'0' OR r->'support'->>'open_cases'<>'0'
 THEN RAISE EXCEPTION 'confirmed empty snapshot did not report zero'; END IF;
 i:='[{"account_key":"11111111-0000-0000-0000-000000000001","lifecycle":"active","at_risk":true,"open_cases":3,"overdue_cases":1}]';
 r:=public.sal_ingest_customer_registry('test-workspace',current_date,'test-source',true,i);
 IF r->'customer_success'->>'accounts_at_risk'<>'1' OR r->'support'->>'open_cases'<>'3'
 THEN RAISE EXCEPTION 'verified aggregate mismatch'; END IF;
 IF public.sal_ingest_customer_registry('test-workspace',current_date,'test-source',true,i)<>r
 THEN RAISE EXCEPTION 'retry changed snapshot'; END IF;
 IF has_table_privilege('authenticated','sal_ops.customer_registry_accounts','SELECT')
 THEN RAISE EXCEPTION 'registry exposed directly'; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub','bbbbbbbb-0000-0000-0000-000000000002',true);
DO $$ BEGIN
 BEGIN
  PERFORM public.sal_customer_registry_status('test-workspace');
  RAISE EXCEPTION 'viewer accessed registry';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
