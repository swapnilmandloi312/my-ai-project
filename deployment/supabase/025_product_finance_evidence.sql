-- Read-only product and finance evidence behind an approved Operations worker lease.
BEGIN;
CREATE FUNCTION sal_ops.product_finance_evidence(p_id uuid,p_lease uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; category_name text; payload jsonb;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT j.category INTO category_name FROM sal_ops.jobs j
 JOIN sal_ops.job_limits l ON l.workspace_id=j.workspace_id
 JOIN sal_ops.agent_controls a ON a.workspace_id=j.workspace_id AND a.category=j.category
 WHERE j.workspace_id=w AND j.id=p_id AND j.lease_id=p_lease
 AND j.lease_until>statement_timestamp() AND j.state='running'
 AND j.approved_by IS NOT NULL AND j.delivery_tool='workspace_operations'
 AND j.evidence='{"snapshot":"workspace"}'::jsonb AND NOT l.stopped AND NOT a.paused
 AND j.category IN ('product','finance','finance_ops');
 IF NOT FOUND THEN RAISE EXCEPTION 'active department lease required' USING ERRCODE='42501'; END IF;

 CASE category_name
 WHEN 'product' THEN
  WITH delivered AS (
   SELECT DISTINCT d.category FROM sal_ops.agent_deliverables d
   JOIN sal_ops.jobs j ON j.workspace_id=d.workspace_id AND j.id=d.job_id AND j.category=d.category
   WHERE d.workspace_id=w AND j.state='succeeded' AND j.approved_by IS NOT NULL
   AND EXISTS(SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w AND e.job_id=j.id AND e.event='succeeded')
  ), backlog AS (
   SELECT category,count(*) AS outstanding FROM sal_ops.jobs
   WHERE workspace_id=w AND id<>p_id AND state IN ('pending','queued','running') GROUP BY category
  )
  SELECT jsonb_build_object('kind','product_production_readiness',
   'verified_category_count',(SELECT count(*) FROM delivered),
   'verified_categories',coalesce((SELECT jsonb_agg(category ORDER BY category) FROM delivered),'[]'::jsonb),
   'open_jobs_by_category',coalesce((SELECT jsonb_object_agg(category,outstanding) FROM backlog),'{}'::jsonb),
   'customer_adoption_status','unmeasured')
  INTO payload;
 WHEN 'finance' THEN
  SELECT jsonb_build_object('kind','provider_spend_position','unit','USD millionths',
   'ledger_configured',l.workspace_id IS NOT NULL,'paid_execution_enabled',l.enabled AND l.cap_microusd>0,
   'cap_microusd',l.cap_microusd,'reserved_microusd',l.reserved_microusd,
   'settled_microusd',l.settled_microusd,
   'remaining_headroom_microusd',greatest(0,l.cap_microusd-l.reserved_microusd-l.settled_microusd),
   'revenue_status','accounting source not connected')
  INTO payload FROM (SELECT w AS workspace_id) s LEFT JOIN sal_ops.spend_limits l USING(workspace_id);
  IF payload->>'ledger_configured'='false' THEN
   payload:=payload || jsonb_build_object('remaining_headroom_microusd',NULL,'paid_execution_enabled',false);
  END IF;
 WHEN 'finance_ops' THEN
  WITH reservations AS (
   SELECT count(*) FILTER (WHERE settled_at IS NULL) AS open_count,
    count(*) FILTER (WHERE settled_at IS NULL AND created_at<=statement_timestamp()-interval '24 hours') AS overdue_count,
    coalesce(sum(ceiling_microusd) FILTER (WHERE settled_at IS NULL),0) AS reserved,
    coalesce(sum(actual_microusd) FILTER (WHERE settled_at IS NOT NULL),0) AS settled,
    count(*) FILTER (WHERE settled_at IS NOT NULL AND actual_microusd>ceiling_microusd) AS overruns
   FROM sal_ops.spend_reservations WHERE workspace_id=w
  )
  SELECT jsonb_build_object('kind','provider_spend_reconciliation','unit','USD millionths',
   'ledger_configured',l.workspace_id IS NOT NULL,'open_reservation_count',r.open_count,
   'overdue_reservation_count',r.overdue_count,'overrun_count',r.overruns,
   'reserved_delta_microusd',l.reserved_microusd-r.reserved,'settled_delta_microusd',l.settled_microusd-r.settled,
   'review_required',l.workspace_id IS NULL OR r.overdue_count>0 OR r.overruns>0
    OR l.reserved_microusd<>r.reserved OR l.settled_microusd<>r.settled)
  INTO payload FROM reservations r LEFT JOIN sal_ops.spend_limits l ON l.workspace_id=w;
 END CASE;
 RETURN payload || jsonb_build_object('observed_at',statement_timestamp(),'source','workspace_operations');
END $$;

REVOKE ALL ON FUNCTION sal_ops.product_finance_evidence(uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
