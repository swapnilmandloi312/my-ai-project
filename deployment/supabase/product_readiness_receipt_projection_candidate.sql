-- Candidate migration; not wired into or deployed by the fallback scheduler.
BEGIN;
CREATE FUNCTION sal_ops.product_readiness_receipt_projection(p_workspace uuid, p_as_of timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 WITH known AS (
  SELECT id FROM sal_ops.workspaces WHERE id=p_workspace
    AND p_as_of IS NOT NULL AND p_as_of<=statement_timestamp()
 ), per_category AS (
  SELECT e.category,count(DISTINCT split_part(e.run_id,':',1)) AS run_count
  FROM sal_ops.verified_scheduled_evidence e JOIN known k ON k.id=e.workspace_id
  WHERE e.verified_at<=p_as_of
  GROUP BY e.category
 )
 SELECT CASE WHEN EXISTS (SELECT FROM known) THEN jsonb_build_object(
  'kind','product_recurring_readiness','as_of',p_as_of AT TIME ZONE 'UTC',
  'source','independently_verified_scheduler_receipts',
  'categories_with_scheduled_evidence',count(*),
  'recurring_verified_categories',count(*) FILTER (WHERE run_count>=2),
  'verified_run_counts',coalesce(jsonb_object_agg(category,run_count),'{}'::jsonb),
  'customer_adoption_status','unmeasured'
 ) END
 FROM per_category
$$;
REVOKE ALL ON FUNCTION sal_ops.product_readiness_receipt_projection(uuid,timestamptz)
 FROM PUBLIC,anon,authenticated,service_role,sal_hourly_worker,sal_job_worker;
COMMIT;
