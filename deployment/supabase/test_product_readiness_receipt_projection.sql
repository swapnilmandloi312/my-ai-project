\set ON_ERROR_STOP on
CREATE SCHEMA sal_ops;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE ROLE sal_hourly_worker;
CREATE ROLE sal_job_worker;
CREATE TABLE sal_ops.workspaces(id uuid PRIMARY KEY);
CREATE TABLE sal_ops.verified_scheduled_evidence(workspace_id uuid NOT NULL, category text NOT NULL, run_id text NOT NULL, verified_at timestamptz NOT NULL);
\ir product_readiness_receipt_projection_candidate.sql
INSERT INTO sal_ops.workspaces VALUES
 ('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
INSERT INTO sal_ops.verified_scheduled_evidence VALUES
 ('00000000-0000-0000-0000-000000000001','research','100:1','2026-11-29T01:00:00Z'),
 ('00000000-0000-0000-0000-000000000001','research','100:2','2026-11-29T01:05:00Z'),
 ('00000000-0000-0000-0000-000000000001','research','101:1','2026-11-29T01:30:00Z'),
 ('00000000-0000-0000-0000-000000000001','product','101:1','2026-11-29T01:30:00Z'),
 ('00000000-0000-0000-0000-000000000002','finance','100:1','2026-11-29T01:00:00Z');
DO $$
DECLARE w uuid:='00000000-0000-0000-0000-000000000001'; old jsonb; v jsonb;
BEGIN
 old:=sal_ops.product_readiness_receipt_projection(w,'2026-11-29T01:10:00Z');
 IF old->'verified_run_counts' IS DISTINCT FROM '{"research":1}'::jsonb OR
 old->>'recurring_verified_categories' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'run attempts incorrectly counted'; END IF;
 v:=sal_ops.product_readiness_receipt_projection(w,'2026-11-29T01:30:00Z');
 IF v->'verified_run_counts' IS DISTINCT FROM '{"research":2,"product":1}'::jsonb OR
 v->>'recurring_verified_categories' IS DISTINCT FROM '1' OR
 v->>'customer_adoption_status' IS DISTINCT FROM 'unmeasured' THEN RAISE EXCEPTION 'cross-scope or incorrect counts'; END IF;
 IF old IS DISTINCT FROM sal_ops.product_readiness_receipt_projection(w,'2026-11-29T01:10:00Z') THEN
  RAISE EXCEPTION 'same cutoff changed';
 END IF;
 IF sal_ops.product_readiness_receipt_projection('00000000-0000-0000-0000-000000000009',now()) IS NOT NULL
 OR sal_ops.product_readiness_receipt_projection(w,now()+interval '1 hour') IS NOT NULL
 OR has_function_privilege('sal_hourly_worker','sal_ops.product_readiness_receipt_projection(uuid,timestamptz)','EXECUTE')
 OR has_function_privilege('authenticated','sal_ops.product_readiness_receipt_projection(uuid,timestamptz)','EXECUTE')
 THEN RAISE EXCEPTION 'untrusted or invalid execution admitted'; END IF;
END $$;
