-- Read-only administrative evidence from workspace controls and stored records.
-- Results expose counts and timestamps, without staff identities or record bodies.
BEGIN;

CREATE FUNCTION sal_ops.admin_operations_evidence(p_id uuid,p_lease uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; category_name text; payload jsonb; observed timestamptz:=statement_timestamp();
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT j.category INTO category_name FROM sal_ops.jobs j
 JOIN sal_ops.job_limits l ON l.workspace_id=j.workspace_id
 JOIN sal_ops.agent_controls a ON a.workspace_id=j.workspace_id AND a.category=j.category
 WHERE j.workspace_id=w AND j.id=p_id AND j.lease_id=p_lease
  AND j.lease_until>observed AND j.state='running' AND j.approved_by IS NOT NULL
  AND NOT l.stopped AND NOT a.paused AND j.delivery_tool='workspace_operations'
  AND j.evidence='{"snapshot":"workspace"}'::jsonb
  AND j.category IN ('hr_ops','recruiting','legal_ops','procurement','knowledge_ops');
 IF NOT FOUND THEN RAISE EXCEPTION 'active admin operations lease required' USING ERRCODE='42501'; END IF;

 CASE category_name
 WHEN 'hr_ops' THEN
  SELECT jsonb_build_object('kind','workspace_access_roster_review','roster_scope','workspace_memberships',
   'members',count(*),
   'founder_accounts',count(*) FILTER (WHERE role='founder'),
   'operator_accounts',count(*) FILTER (WHERE role='operator'),
   'viewer_accounts',count(*) FILTER (WHERE role='viewer'),
   'unrecognized_roles',count(*) FILTER (WHERE role NOT IN ('founder','operator','viewer')),
   'single_founder_dependency',count(*) FILTER (WHERE role='founder')=1)
  INTO payload FROM sal_ops.members WHERE workspace_id=w;

 WHEN 'recruiting' THEN
  SELECT jsonb_build_object('kind','recruiting_workflow_readiness','scope','internal_task_tracker',
   'tracked_tasks',count(*),
   'pending_tasks',count(*) FILTER (WHERE status='pending'),
   'blocked_tasks',count(*) FILTER (WHERE status='blocked'),
   'active_without_evidence',count(*) FILTER (
    WHERE status IN ('pending','in_progress','blocked')
    AND CASE WHEN jsonb_typeof(evidence_refs)='array' THEN jsonb_array_length(evidence_refs)=0 ELSE true END
   ),
   'oldest_open_task_update_at',min(updated_at) FILTER (WHERE status IN ('pending','in_progress','blocked')))
  INTO payload FROM sal_ops.tasks WHERE workspace_id=w AND category='recruiting';

 WHEN 'legal_ops' THEN
  SELECT jsonb_build_object('kind','legal_evidence_handoff_review','scope','internal_task_tracker',
   'tracked_tasks',count(*),
   'open_p0',count(*) FILTER (WHERE priority='P0' AND status IN ('pending','in_progress','blocked')),
   'blocked_tasks',count(*) FILTER (WHERE status='blocked'),
   'open_with_document_refs',count(*) FILTER (
    WHERE status IN ('pending','in_progress','blocked')
    AND CASE WHEN jsonb_typeof(evidence_refs)='array' THEN jsonb_array_length(evidence_refs)>0 ELSE false END
   ),
   'completed_tasks',count(*) FILTER (WHERE status='completed'))
  INTO payload FROM sal_ops.tasks WHERE workspace_id=w AND category='legal_ops';

 WHEN 'procurement' THEN
  SELECT jsonb_build_object('kind','procurement_gate_reconciliation','scope','workspace_spend_ledger',
   'spend_gate_enabled',l.enabled AND l.cap_microusd>0,
   'pending_reservations',r.unsettled,
   'settled_reservations',r.settled,
   'reserved_ledger_reconciles',l.reserved_microusd=r.pending_total,
   'settled_ledger_reconciles',l.settled_microusd=r.settled_total,
   'cap_exceeded',l.reserved_microusd::numeric+l.settled_microusd>l.cap_microusd)
  INTO payload FROM sal_ops.spend_limits l
  CROSS JOIN LATERAL (
   SELECT count(*) FILTER (WHERE settled_at IS NULL) AS unsettled,
    count(*) FILTER (WHERE settled_at IS NOT NULL) AS settled,
    coalesce(sum(ceiling_microusd) FILTER (WHERE settled_at IS NULL),0) AS pending_total,
    coalesce(sum(actual_microusd) FILTER (WHERE settled_at IS NOT NULL),0) AS settled_total
   FROM sal_ops.spend_reservations WHERE workspace_id=l.workspace_id
  ) r WHERE l.workspace_id=w;
  IF payload IS NULL THEN
   payload:=jsonb_build_object('kind','procurement_gate_reconciliation','scope','workspace_spend_ledger',
    'ledger_configured',false);
  ELSE
   payload:=payload||jsonb_build_object('ledger_configured',true);
  END IF;

 WHEN 'knowledge_ops' THEN
  WITH latest AS (
   SELECT DISTINCT ON (memory_key) revision,recorded_at,source_job_id
   FROM sal_ops.company_memory WHERE workspace_id=w
   ORDER BY memory_key,revision DESC
  )
  SELECT jsonb_build_object('kind','knowledge_provenance_and_freshness','scope','company_memory',
   'current_entries',count(*),
   'multirevision_entries',count(*) FILTER (WHERE revision>1),
   'deliverable_linked_entries',count(*) FILTER (WHERE source_job_id IS NOT NULL),
   'external_reference_only_entries',count(*) FILTER (WHERE source_job_id IS NULL),
   'older_than_90_days',count(*) FILTER (WHERE recorded_at<observed-interval '90 days'),
   'latest_entry_at',max(recorded_at))
  INTO payload FROM latest;
 END CASE;
 RETURN payload||jsonb_build_object('observed_at',observed,'source','workspace_operations');
END $$;

REVOKE ALL ON FUNCTION sal_ops.admin_operations_evidence(uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION sal_ops.admin_operations_evidence(uuid,uuid) TO sal_hourly_worker;
COMMIT;
