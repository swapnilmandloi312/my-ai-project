-- Disposable PostgreSQL suite. This routed wrapper models a security-definer Operations dispatcher.
INSERT INTO sal_ops.worker_bindings(role_name,workspace_id)
VALUES('sal_hourly_worker','11111111-1111-1111-1111-111111111111');
INSERT INTO sal_ops.agent_profiles(category,required_evidence)
SELECT category,ARRAY['snapshot'] FROM unnest(ARRAY['product','finance','finance_ops','engineering']) AS a(category);
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
SELECT w.id, a.category, false FROM sal_ops.workspaces w CROSS JOIN
 unnest(ARRAY['product','finance','finance_ops','engineering']) AS a(category);
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=10;
UPDATE sal_ops.spend_limits SET enabled=true,cap_microusd=200,reserved_microusd=40,settled_microusd=30
WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.spend_reservations(workspace_id,request_key,ceiling_microusd,actual_microusd,created_at,settled_at,receipt_ref)
VALUES
 ('11111111-1111-1111-1111-111111111111','overdue',50,NULL,now()-interval '25 hours',NULL,NULL),
 ('11111111-1111-1111-1111-111111111111','overrun',20,30,now(),now(),'private receipt'),
 ('22222222-2222-2222-2222-222222222222','foreign',900,NULL,now()-interval '25 hours',NULL,NULL);

INSERT INTO sal_ops.jobs(id,workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
SELECT id::uuid,workspace_id::uuid,category,key,
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 '{"snapshot":"workspace"}','workspace_operations',state
FROM (VALUES
 ('33333333-0000-0000-0000-000000000001','11111111-1111-1111-1111-111111111111','product','product','queued'),
 ('33333333-0000-0000-0000-000000000002','11111111-1111-1111-1111-111111111111','finance','finance','queued'),
 ('33333333-0000-0000-0000-000000000003','11111111-1111-1111-1111-111111111111','finance_ops','financeops','queued'),
 ('33333333-0000-0000-0000-000000000004','11111111-1111-1111-1111-111111111111','engineering','verified','succeeded'),
 ('33333333-0000-0000-0000-000000000005','22222222-2222-2222-2222-222222222222','finance','foreign','queued')
) fixture(id,workspace_id,category,key,state);

INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,body,commit_lease)
VALUES('11111111-1111-1111-1111-111111111111','33333333-0000-0000-0000-000000000004','engineering','workspace_operations','{"category":"engineering","tool":"workspace_operations","kind":"evidence_review","requires_review":true}','44444444-0000-0000-0000-000000000004');
CREATE FUNCTION sal_ops.test_product_finance_route(p_id uuid,p_lease uuid) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT sal_ops.product_finance_evidence(p_id,p_lease);
$$;
REVOKE ALL ON FUNCTION sal_ops.test_product_finance_route(uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION sal_ops.test_product_finance_route(uuid,uuid) TO sal_hourly_worker;

DO $$ BEGIN
 IF has_function_privilege('sal_hourly_worker','sal_ops.product_finance_evidence(uuid,uuid)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.product_finance_evidence(uuid,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'private helper exposed'; END IF;
END $$;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
DECLARE leased jsonb; output jsonb; payload jsonb;
BEGIN
 FOR i IN 1..3 LOOP
  leased:=sal_ops.claim_operations_evidence_job();
  IF leased IS NULL THEN RAISE EXCEPTION 'fixture job not claimed'; END IF;
  output:=sal_ops.test_product_finance_route((leased->>'id')::uuid,(leased->>'lease_id')::uuid);
  CASE leased->>'category'
   WHEN 'product' THEN
    IF output->>'kind' IS DISTINCT FROM 'product_production_readiness'
     OR output->'verified_categories' IS DISTINCT FROM '["engineering"]'::jsonb
     OR output->'open_jobs_by_category' IS DISTINCT FROM '{"finance":1,"finance_ops":1}'::jsonb
    THEN RAISE EXCEPTION 'product readiness evidence incorrect'; END IF;
   WHEN 'finance' THEN
    IF output->>'kind' IS DISTINCT FROM 'provider_spend_position'
     OR output->>'remaining_headroom_microusd' IS DISTINCT FROM '130'
     OR output->>'settled_microusd' IS DISTINCT FROM '30'
    THEN RAISE EXCEPTION 'finance position evidence incorrect'; END IF;
   WHEN 'finance_ops' THEN
    IF output->>'kind' IS DISTINCT FROM 'provider_spend_reconciliation'
     OR output->>'open_reservation_count' IS DISTINCT FROM '1'
     OR output->>'overdue_reservation_count' IS DISTINCT FROM '1'
     OR output->>'overrun_count' IS DISTINCT FROM '1'
     OR output->>'reserved_delta_microusd' IS DISTINCT FROM '-10'
     OR output->>'review_required' IS DISTINCT FROM 'true'
     OR output::text LIKE '%private receipt%'
    THEN RAISE EXCEPTION 'finance reconciliation evidence incorrect'; END IF;
   ELSE RAISE EXCEPTION 'unexpected category';
  END CASE;
  BEGIN
   PERFORM sal_ops.test_product_finance_route((leased->>'id')::uuid,'55555555-0000-0000-0000-000000000001');
   RAISE EXCEPTION 'wrong lease accepted';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  payload:=jsonb_build_object('category',leased->>'category','tool','workspace_operations','kind','evidence_review',
   'source_evidence',output,'recorded_evidence',leased->'evidence','requires_review',true);
  IF NOT sal_ops.finish_evidence_job((leased->>'id')::uuid,(leased->>'lease_id')::uuid,payload)
  THEN RAISE EXCEPTION 'deliverable not accepted'; END IF;
 END LOOP;
 IF sal_ops.claim_operations_evidence_job() IS NOT NULL THEN RAISE EXCEPTION 'foreign job claimed'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM sal_ops.agent_deliverables d JOIN sal_ops.job_events e ON e.job_id=d.job_id AND e.workspace_id=d.workspace_id
     WHERE e.event='succeeded' AND d.category IN ('product','finance','finance_ops'))<>3
 THEN RAISE EXCEPTION 'persisted category evidence or event missing'; END IF;
END $$;
