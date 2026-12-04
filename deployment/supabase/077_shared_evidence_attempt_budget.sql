BEGIN;

-- Share the standing rolling limits across approved and recurring evidence leases.
-- Retain the existing admission behavior in workspaces without a standing policy.

CREATE OR REPLACE FUNCTION sal_ops.service_budget_available(p_workspace uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $function$
DECLARE cap sal_ops.service_rolling_budgets%ROWTYPE; policy sal_ops.service_renewal_policies%ROWTYPE;
 stamp timestamptz:=clock_timestamp(); hour_used int; day_used int; week_used int;
BEGIN
 SELECT * INTO policy FROM sal_ops.service_renewal_policies WHERE workspace_id=p_workspace;
 SELECT * INTO cap FROM sal_ops.service_rolling_budgets WHERE workspace_id=p_workspace;
 IF NOT FOUND THEN RETURN policy.workspace_id IS NULL; END IF;
 IF cap.revoked_at IS NOT NULL OR cap.expires_at<=stamp THEN RETURN false; END IF;
 IF policy.workspace_id IS NOT NULL AND (
   policy.revoked_at IS NOT NULL OR stamp<policy.not_before OR stamp>=policy.authorized_until
   OR cap.hourly_limit>policy.hourly_limit OR cap.daily_limit>policy.daily_limit
   OR cap.concurrency_limit>policy.concurrency_limit
   OR NOT EXISTS (
     SELECT FROM sal_ops.activation_envelopes WHERE workspace_id=p_workspace
      AND revoked_at IS NULL AND expires_at>stamp AND eligible_categories<@policy.eligible_categories)
   OR NOT EXISTS (SELECT FROM sal_ops.spend_limits WHERE workspace_id=p_workspace
     AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
 ) THEN RETURN false; END IF;
 SELECT count(*) FILTER(WHERE claimed_at>stamp-interval '1 hour'),
        count(*) FILTER(WHERE claimed_at>stamp-interval '24 hours'),count(*)
 INTO hour_used,day_used,week_used FROM sal_ops.service_rolling_attempts
 WHERE workspace_id=p_workspace AND claimed_at>stamp-interval '7 days';
 RETURN hour_used<cap.hourly_limit AND day_used<cap.daily_limit
 AND (policy.workspace_id IS NULL OR week_used<policy.weekly_limit)
 AND (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=p_workspace AND (service_policy_id IS NOT NULL OR (policy.workspace_id IS NOT NULL AND delivery_tool IS NOT NULL))
   AND state='running' AND lease_until>stamp)<cap.concurrency_limit;
END
$function$;

CREATE OR REPLACE FUNCTION sal_ops.account_service_budget_attempt() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $function$
BEGIN
 IF NEW.state<>'running' THEN RETURN NEW; END IF;
 IF NEW.service_policy_id IS NULL AND (NEW.delivery_tool IS NULL OR NOT EXISTS (
   SELECT FROM sal_ops.service_renewal_policies WHERE workspace_id=NEW.workspace_id
 )) THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' THEN
  IF OLD.state='running' AND NEW.lease_id IS NOT DISTINCT FROM OLD.lease_id
    AND NEW.attempts=OLD.attempts THEN RETURN NEW; END IF;
 END IF;
 IF NEW.lease_id IS NULL OR NEW.lease_until IS NULL OR NEW.attempts NOT BETWEEN 1 AND 3
 THEN RAISE EXCEPTION 'invalid service lease' USING ERRCODE='22023'; END IF;
 -- The broker holds this same workspace lock before charging or claiming.
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=NEW.workspace_id AND NOT stopped FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'workspace stopped' USING ERRCODE='42501'; END IF;
 IF EXISTS (SELECT FROM sal_ops.service_renewal_policies WHERE workspace_id=NEW.workspace_id)
 AND NOT EXISTS (SELECT FROM sal_ops.activation_envelopes e JOIN sal_ops.job_limits l USING(workspace_id)
   WHERE e.workspace_id=NEW.workspace_id AND l.attempts_used<=e.max_total_attempts)
 THEN RAISE EXCEPTION 'activation envelope exhausted' USING ERRCODE='54000'; END IF;
 IF NOT sal_ops.service_budget_available(NEW.workspace_id)
 THEN RAISE EXCEPTION 'service rolling budget unavailable' USING ERRCODE='54000'; END IF;
 INSERT INTO sal_ops.service_rolling_attempts(workspace_id,job_id,category,lease_id,attempt)
 VALUES(NEW.workspace_id,NEW.id,NEW.category,NEW.lease_id,NEW.attempts);
 RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION sal_ops.claim_evidence_job_for_tool(p_tool text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $function$
DECLARE w uuid; lim sal_ops.job_limits%ROWTYPE; j sal_ops.jobs%ROWTYPE; budget_ready boolean;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF lim.stopped THEN RETURN NULL; END IF;
 UPDATE sal_ops.jobs q
 SET state='cancelled',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp()
 WHERE q.workspace_id=w AND q.state IN ('queued','running') AND q.delivery_tool='git_revision'
 AND (p_tool IS NULL OR p_tool=q.delivery_tool) AND (NOT sal_ops.evidence_policy_current(w,q.id) OR
      (q.service_policy_id IS NOT NULL AND NOT sal_ops.service_evidence_current(w,q.service_policy_id)));
 WITH expired AS (
  UPDATE sal_ops.jobs SET state=CASE WHEN attempts>=3 THEN 'failed' ELSE 'queued' END,
   lease_id=NULL,lease_until=NULL,available_at=clock_timestamp()+make_interval(secs=>power(2,attempts)::int),updated_at=clock_timestamp()
   WHERE workspace_id=w AND state='running' AND delivery_tool IS NOT NULL
   AND (p_tool IS NULL OR delivery_tool=p_tool) AND lease_until<=clock_timestamp()
   RETURNING workspace_id,id,attempts,state,available_at
 )
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 SELECT workspace_id,id,'evidence_attempt_failure',
  jsonb_build_object('reason','lease_expired','attempt',attempts,'state',state,
   'retry_at',CASE WHEN state='queued' THEN available_at END)
 FROM expired;
 IF lim.attempts_used>=lim.attempt_limit THEN RETURN NULL; END IF;
 budget_ready:=sal_ops.service_budget_available(w);
 IF EXISTS (SELECT FROM sal_ops.service_renewal_policies WHERE workspace_id=w)
 AND (NOT budget_ready OR NOT EXISTS (SELECT FROM sal_ops.activation_envelopes
   WHERE workspace_id=w AND max_total_attempts>lim.attempts_used)) THEN RETURN NULL; END IF;
 IF p_tool='git_revision' AND budget_ready THEN PERFORM sal_ops.materialize_service_evidence(w); END IF;
 SELECT q.* INTO j FROM sal_ops.jobs q JOIN sal_ops.agent_controls a ON a.workspace_id=q.workspace_id AND a.category=q.category
 WHERE q.workspace_id=w AND q.delivery_tool IS NOT NULL AND (p_tool IS NULL OR q.delivery_tool=p_tool) AND q.state='queued' AND (q.approved_by IS NOT NULL OR (budget_ready AND sal_ops.service_evidence_current(w,q.service_policy_id))) AND NOT a.paused
 AND sal_ops.evidence_policy_current(w,q.id)
 AND q.available_at<=clock_timestamp() AND q.attempts<3 ORDER BY q.created_at,q.id LIMIT 1 FOR UPDATE OF q SKIP LOCKED;
 IF NOT FOUND THEN RETURN NULL; END IF;
 UPDATE sal_ops.job_limits SET attempts_used=attempts_used+1 WHERE workspace_id=w;
 UPDATE sal_ops.jobs SET state='running',attempts=attempts+1,lease_id=gen_random_uuid(),lease_until=clock_timestamp()+interval '60 seconds',updated_at=clock_timestamp()
 WHERE id=j.id RETURNING * INTO j;
 RETURN jsonb_build_object('id',j.id,'lease_id',j.lease_id,'category',j.category,'evidence',j.evidence,'tool',j.delivery_tool);
END
$function$;

COMMIT;
