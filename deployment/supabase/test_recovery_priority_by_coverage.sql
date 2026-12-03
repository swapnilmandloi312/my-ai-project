-- Disposable fixture only; no scheduler state is changed outside this test.
BEGIN;
DO $$
DECLARE w constant uuid:='11111111-1111-1111-1111-111111111111';
 j constant uuid:='10101010-0000-0000-0000-000000000001'; j2 uuid;
 sorted text[];
BEGIN
 DELETE FROM sal_ops.verified_scheduled_evidence WHERE workspace_id=w;
 IF NOT sal_ops.database_evidence_needs_second_receipt(w,'engineering')
 THEN RAISE EXCEPTION 'no-receipt category deemed accepted'; END IF;
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,run_id,category)
 VALUES(w,j,'882001:1','engineering');
 IF NOT sal_ops.database_evidence_needs_second_receipt(w,'engineering')
 THEN RAISE EXCEPTION 'one-receipt category deemed accepted'; END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,evidence)
 SELECT w,category,'test-second-receipt-coverage',requested_by,evidence FROM sal_ops.jobs WHERE id=j
 RETURNING id INTO j2;
 INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,run_id,category)
 VALUES(w,j2,'882002:1','engineering');
 IF sal_ops.database_evidence_needs_second_receipt(w,'engineering')
 OR NOT sal_ops.database_evidence_needs_second_receipt(w,'quality')
 THEN RAISE EXCEPTION 'wrong workspace/category receipt scope'; END IF;
 WITH candidates(category,due,continuation) AS (VALUES
   ('engineering',TIMESTAMPTZ '2026-01-01 02:30:00+00',true),
   ('research',TIMESTAMPTZ '2026-01-01 03:00:00+00',true),
   ('market_research',TIMESTAMPTZ '2026-01-01 03:30:00+00',true),
   ('automation',TIMESTAMPTZ '2026-01-01 00:30:00+00',false)
 ), ranked AS (
  SELECT *,row_number() OVER (
   PARTITION BY continuation AND due>TIMESTAMPTZ '2026-01-01 01:00:00+00'
   ORDER BY (continuation AND due>TIMESTAMPTZ '2026-01-01 01:00:00+00'
    AND sal_ops.database_evidence_needs_second_receipt(w,category)) DESC,due,category
  ) lane_rank FROM candidates
 ), scored AS (
  SELECT *,sal_ops.database_evidence_dispatch_priority(
   due,TIMESTAMPTZ '2026-01-01 05:00:00+00',continuation,lane_rank) tier FROM ranked
 ) SELECT array_agg(category ORDER BY tier,CASE WHEN tier=1 THEN lane_rank END,due,category) INTO sorted FROM scored;
 IF sorted IS DISTINCT FROM ARRAY['automation','research','market_research','engineering']
 THEN RAISE EXCEPTION 'aging or uncovered recovery order incorrect: %',sorted; END IF;
 IF has_function_privilege('sal_hourly_worker','sal_ops.database_evidence_needs_second_receipt(uuid,text)','EXECUTE')
 THEN RAISE EXCEPTION 'worker may read internal receipt coverage'; END IF;
END $$;
ROLLBACK;
