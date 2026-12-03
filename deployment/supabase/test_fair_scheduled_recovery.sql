-- Disposable ordering and privilege regression; no production claims.
BEGIN;
DO $$
DECLARE actual text[];
BEGIN
 WITH inputs(name,due,continuation,lane_rank) AS (VALUES
  ('aged',TIMESTAMPTZ '2026-01-01 01:00:00+00',false,1),
  ('ordinary',TIMESTAMPTZ '2026-01-01 02:00:00+00',false,2),
  ('recovery1',TIMESTAMPTZ '2026-01-01 03:00:00+00',true,1),
  ('recovery2',TIMESTAMPTZ '2026-01-01 03:30:00+00',true,2),
  ('recovery3',TIMESTAMPTZ '2026-01-01 04:00:00+00',true,3)),
 scored AS (
  SELECT name,due,sal_ops.database_evidence_dispatch_priority(
    due,TIMESTAMPTZ '2026-01-01 05:00:00+00',continuation,lane_rank) AS tier FROM inputs)
 SELECT array_agg(name ORDER BY tier,due) INTO actual FROM scored;
 IF actual IS DISTINCT FROM ARRAY['aged','recovery1','recovery2','ordinary','recovery3']
 THEN RAISE EXCEPTION 'unexpected dispatch order: %',actual; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.database_evidence_dispatch_priority(timestamptz,timestamptz,boolean,bigint)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.run_database_evidence_fallback(text)','EXECUTE')
 OR has_function_privilege('anon','sal_ops.run_database_evidence_fallback(text)','EXECUTE')
 THEN RAISE EXCEPTION 'unexpected scheduler access'; END IF;
END $$;
ROLLBACK;
