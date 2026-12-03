BEGIN;

-- Only the verified ledger can show that a reviewed category already has
-- two distinct scheduled runs. No count is written and no work is admitted.
CREATE FUNCTION sal_ops.database_evidence_needs_second_receipt(p_workspace uuid,p_category text)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT count(*)<2 FROM (
  SELECT DISTINCT split_part(v.run_id,':',1)
  FROM sal_ops.verified_scheduled_evidence v
  WHERE v.workspace_id=p_workspace AND v.category=p_category
  LIMIT 2
 ) independent_runs
$$;

REVOKE ALL ON FUNCTION sal_ops.database_evidence_needs_second_receipt(uuid,text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE OR REPLACE FUNCTION sal_ops.run_database_evidence_fallback(p_slug text)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE w uuid; item record; v_run bigint; v_job uuid; lease uuid; payload jsonb; completed int:=0; stamp timestamptz; dispatch_slots int;
BEGIN
 SELECT r.runid INTO v_run FROM cron.job_run_details r JOIN cron.job c USING(jobid)
 WHERE c.jobname='swapnil-ai-labs-database-evidence-fallback' AND c.active
  AND r.status='running' AND r.job_pid=pg_backend_pid() AND r.username=session_user
 ORDER BY r.runid DESC LIMIT 1;
 IF NOT FOUND THEN RETURN 0; END IF;
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT FROM sal_ops.spend_limits WHERE workspace_id=w
   AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
 THEN RETURN 0; END IF;
 stamp:=clock_timestamp();
 dispatch_slots:=sal_ops.database_evidence_dispatch_headroom(w,stamp);
 IF dispatch_slots=0 THEN RETURN 0; END IF;
 FOR item IN
 WITH eligible AS (
  SELECT candidate.*,EXISTS(SELECT FROM sal_ops.job_events a
    WHERE a.workspace_id=w AND a.event='activation_controller_grant'
      AND a.detail->>'policy_id'=candidate.id::text AND a.detail->>'continuation'='true') AS continuation
  FROM (
  SELECT DISTINCT ON (j.category) p.id,j.category,j.evidence,j.delivery_tool,p.next_due
  FROM sal_ops.service_evidence_policies p
  JOIN sal_ops.worker_bindings b ON b.role_name=p.worker_role AND b.workspace_id=w AND b.enabled
  JOIN sal_ops.jobs j ON j.workspace_id=p.workspace_id AND j.id=p.template_id
  JOIN sal_ops.agent_controls a ON a.workspace_id=w AND a.category=j.category AND NOT a.paused
  JOIN sal_ops.activation_envelopes e ON e.workspace_id=w AND e.revoked_at IS NULL
    AND e.expires_at>clock_timestamp() AND j.category=ANY(e.eligible_categories)
  WHERE p.workspace_id=w AND p.revoked_at IS NULL AND p.remaining>0 AND p.expires_at>clock_timestamp()
   AND p.next_due<=clock_timestamp()
   AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
   AND (j.delivery_tool<>'git_revision' OR NOT EXISTS(
    SELECT FROM sal_ops.job_events WHERE workspace_id=w AND event='hosted_evidence_claim'
    AND detail->>'event'='schedule' AND recorded_at>clock_timestamp()-interval '90 minutes'))
   AND NOT EXISTS(SELECT FROM sal_ops.jobs q WHERE q.workspace_id=w AND q.category=j.category AND q.state IN ('queued','running','pending'))
  ORDER BY j.category,p.next_due,p.id
  ) candidate
 ), verified_readiness AS (
  SELECT eligible.*,CASE WHEN continuation AND next_due>stamp-interval '4 hours'
   THEN sal_ops.database_evidence_needs_second_receipt(w,category) ELSE false END AS needs_receipt
  FROM eligible
 ), ranked AS (
  SELECT verified_readiness.*,row_number() OVER (
   PARTITION BY continuation AND next_due>stamp-interval '4 hours'
   ORDER BY needs_receipt DESC,next_due,id
  ) lane_rank
  FROM verified_readiness
 ), scored AS (
  SELECT ranked.*,sal_ops.database_evidence_dispatch_priority(next_due,stamp,continuation,lane_rank) AS tier
  FROM ranked
 )
 SELECT id,category,evidence,delivery_tool FROM scored
 ORDER BY tier,CASE WHEN tier=1 THEN lane_rank END,next_due,id LIMIT dispatch_slots
 LOOP
  EXIT WHEN NOT sal_ops.service_budget_available(w);
  UPDATE sal_ops.job_limits SET attempts_used=attempts_used+1
  WHERE workspace_id=w AND NOT stopped AND attempts_used<attempt_limit
  AND attempts_used<(SELECT max_total_attempts FROM sal_ops.activation_envelopes WHERE workspace_id=w);
  EXIT WHEN NOT FOUND;
  lease:=gen_random_uuid();
  INSERT INTO sal_ops.jobs(workspace_id,category,request_key,evidence,delivery_tool,state,service_policy_id,attempts,lease_id,lease_until)
  VALUES(w,item.category,'db-cron:'||v_run||':'||item.category,item.evidence,item.delivery_tool,'running',item.id,1,lease,clock_timestamp()+interval '20 seconds')
  RETURNING id INTO v_job;
  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  VALUES(w,v_job,'database_scheduled_claim',jsonb_build_object('run_id',v_run,'lease',lease,'actor',session_user,'policy_id',item.id));
  payload:=sal_ops.database_scheduled_source(item.category,item.delivery_tool,item.evidence);
  IF payload IS NULL OR NOT EXISTS(SELECT FROM sal_ops.service_evidence_policies p
   JOIN sal_ops.activation_envelopes e ON e.workspace_id=p.workspace_id
   WHERE p.id=item.id AND p.revoked_at IS NULL AND p.expires_at>clock_timestamp()
    AND e.revoked_at IS NULL AND e.expires_at>clock_timestamp())
   OR NOT EXISTS(SELECT FROM sal_ops.jobs WHERE id=v_job AND state='running' AND lease_id=lease AND lease_until>clock_timestamp())
  THEN
   UPDATE sal_ops.jobs SET state='failed',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp() WHERE id=v_job;
   INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
   VALUES(w,v_job,'evidence_attempt_failure',jsonb_build_object('reason','database_fallback_source_unavailable','attempt',1));
   CONTINUE;
  END IF;
  UPDATE sal_ops.service_evidence_policies SET remaining=remaining-1,next_due=clock_timestamp()+interval '55 minutes' WHERE id=item.id;
  INSERT INTO sal_ops.agent_deliverables(workspace_id,job_id,category,tool,body,commit_lease)
  VALUES(w,v_job,item.category,item.delivery_tool,jsonb_build_object('category',item.category,'tool',item.delivery_tool,'kind','evidence_review',
    'requires_review',true,'recorded_evidence',item.evidence,'source_evidence',payload),lease);
  UPDATE sal_ops.jobs SET state='succeeded',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp() WHERE id=v_job;
  completed:=completed+1;
 END LOOP;
 RETURN completed;
END $function$;

COMMIT;
