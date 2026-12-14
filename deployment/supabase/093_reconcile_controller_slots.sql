BEGIN;
-- Preserve the existing invoker, ACLs, controller gates and workspace lock.
-- Reconcile unused authorized occurrences displaced by shared one-time work.
DO $patch$
DECLARE original text:=pg_get_functiondef('sal_ops.advance_production_activation(text)'::regprocedure);
 marker constant text:=$m$ RETURN jsonb_build_object('status','evaluated','verified',verified,'target',target,'grants',grants);$m$;
 addition constant text:=$body$
 IF sal_ops.service_budget_available(w) AND EXISTS (
   SELECT FROM sal_ops.service_renewal_policies r WHERE r.workspace_id=w
    AND r.revoked_at IS NULL AND r.not_before<=stamp AND r.authorized_until>stamp
    AND env.eligible_categories<@r.eligible_categories
 ) THEN
  DECLARE outstanding integer; previous_limit integer; next_limit integer;
  BEGIN
   SELECT coalesce(sum(p.remaining),0) INTO outstanding
   FROM sal_ops.service_evidence_policies p
   JOIN sal_ops.jobs j ON (j.workspace_id,j.id)=(p.workspace_id,p.template_id)
   JOIN sal_ops.agent_controls a ON a.workspace_id=w AND a.category=j.category
   JOIN sal_ops.worker_bindings b ON b.workspace_id=w AND b.role_name=p.worker_role AND b.enabled
   WHERE p.workspace_id=w AND p.controller_grant AND p.revoked_at IS NULL
    AND p.remaining>0 AND p.next_due<p.expires_at AND p.expires_at>clock_timestamp()
    AND NOT a.paused AND j.category=ANY(env.eligible_categories)
    AND j.state='succeeded' AND j.approved_by IS NOT NULL
    AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
    AND sal_ops.enrolled_service_scope_allows(w,j.category,j.delivery_tool,j.id,j.evidence,p.expires_at)
    AND NOT sal_ops.recurring_category_has_blocking_job(w,j.category)
    AND EXISTS (SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w
      AND e.job_id=j.id AND e.event='activation_controller_grant'
      AND e.detail->>'policy_id'=p.id::text AND e.detail->>'category'=j.category)
    AND NOT EXISTS (SELECT FROM sal_ops.jobs f WHERE f.workspace_id=w
      AND f.service_policy_id=p.id AND f.state IN ('failed','cancelled'));
   SELECT attempt_limit INTO STRICT previous_limit FROM sal_ops.job_limits WHERE workspace_id=w;
   next_limit:=least(1000,env.max_total_attempts,lim.attempts_used+outstanding);
   IF next_limit>previous_limit THEN
    UPDATE sal_ops.job_limits SET attempt_limit=next_limit WHERE workspace_id=w;
    INSERT INTO sal_ops.job_events(workspace_id,event,detail)
    VALUES(w,'controller_slots_reconciled',jsonb_build_object('actor',session_user,
     'previous_limit',previous_limit,'released_limit',next_limit,
     'attempts_used',lim.attempts_used,'outstanding',outstanding));
   END IF;
  END;
 END IF;
$body$;
BEGIN
 IF cardinality(string_to_array(original,marker))<>2 OR position('controller_slots_reconciled' in original)>0
    OR position('sal_ops.recurring_category_has_blocking_job' in original)=0
    OR position('WHERE workspace_id=w FOR UPDATE' in original)=0
 THEN RAISE EXCEPTION 'unexpected controller revision'; END IF;
 EXECUTE replace(original,marker,addition||marker);
END $patch$;
COMMIT;
