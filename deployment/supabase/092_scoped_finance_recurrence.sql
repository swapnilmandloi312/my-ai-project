BEGIN;

ALTER TABLE sal_ops.jobs DROP CONSTRAINT jobs_request_identity,
 ADD CONSTRAINT jobs_request_identity CHECK (
  (requested_by IS NOT NULL AND service_policy_id IS NULL)
  OR (requested_by IS NULL AND service_policy_id IS NOT NULL AND approved_by IS NULL AND
    ((category IN ('engineering','architecture','automation','backend','devops','frontend','quality','technical_writing')
       AND delivery_tool IS NOT DISTINCT FROM 'git_revision')
     OR (category='research' AND delivery_tool IS NOT DISTINCT FROM 'crossref_doi')
     OR (category='market_research' AND delivery_tool IS NOT DISTINCT FROM 'world_bank_indicator')
     OR (category='data_engineering' AND delivery_tool IS NOT DISTINCT FROM 'world_bank_quality')
     OR (category='model_eval' AND delivery_tool IS NOT DISTINCT FROM 'world_bank_forecast')
     OR (category='competitive_intelligence' AND delivery_tool IS NOT DISTINCT FROM 'npm_download_comparison')
     OR (category IN ('finance','finance_ops') AND delivery_tool IS NOT DISTINCT FROM 'workspace_operations'
         AND evidence IS NOT DISTINCT FROM '{"snapshot":"workspace"}'::jsonb AND request_key LIKE 'db-cron:%')
     OR (category='developer_relations' AND delivery_tool IS NOT DISTINCT FROM 'developer_docs_manifest')))
 );

CREATE OR REPLACE FUNCTION sal_ops.service_evidence_template_supported(p_category text,p_tool text,p_request jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(
  (p_tool='git_revision' AND p_category IN ('engineering','architecture','automation','backend',
   'devops','frontend','quality','technical_writing')
   AND p_request=jsonb_build_object('source_revision',p_request->>'source_revision')
   AND p_request->>'source_revision' ~ '^[0-9a-f]{40}$')
  OR (p_tool='workspace_operations' AND p_category IN ('finance','finance_ops')
      AND p_request='{"snapshot":"workspace"}'::jsonb)
  OR sal_ops.is_developer_docs_request(p_category,p_tool,p_request)
  OR sal_ops.scheduled_npm_point_url(p_category,p_tool,p_request,1) IS NOT NULL
  OR sal_ops.public_evidence_url(p_category,p_tool,p_request) IS NOT NULL,false)
  OR sal_ops.is_world_bank_analysis(p_category,p_tool,p_request)
$$;

-- The scheduler and independent verifier each read the underlying accounting
-- ledger. Only aggregates leave this function and only inside the private schema.
CREATE FUNCTION sal_ops.scheduled_finance_snapshot(w uuid,category_name text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE payload jsonb;
BEGIN
 IF NOT EXISTS (SELECT FROM sal_ops.spend_limits WHERE workspace_id=w) THEN RETURN NULL; END IF;
 CASE category_name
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
 ELSE RETURN NULL;
 END CASE;
 RETURN payload || jsonb_build_object('source','workspace_operations');
END $$;

-- Require positive enrollment even for workspaces with legacy unpinned grants.
CREATE FUNCTION sal_ops.scheduled_finance_pinned(w uuid,cat text,policy uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT EXISTS(
  SELECT FROM sal_ops.service_evidence_policies p
  JOIN sal_ops.service_scope_enrollments s USING(workspace_id,template_id)
  JOIN sal_ops.service_renewal_policies r USING(workspace_id)
  JOIN sal_ops.jobs j ON j.workspace_id=w AND j.id=p.template_id AND j.category=cat
  JOIN sal_ops.agent_deliverables d ON d.workspace_id=w AND d.job_id=j.id AND d.category=cat
  WHERE p.id=policy AND p.workspace_id=w AND p.controller_grant AND p.revoked_at IS NULL
   AND s.category=cat AND s.tool='workspace_operations' AND s.template_evidence='{"snapshot":"workspace"}'::jsonb
   AND s.expires_at>=p.expires_at AND s.enrolled_by=r.authorized_by
   AND cat=ANY(r.eligible_categories) AND r.revoked_at IS NULL AND r.authorized_until>=p.expires_at
   AND r.not_before<=statement_timestamp() AND s.enrolled_at<=statement_timestamp()
   AND j.delivery_tool=s.tool AND j.evidence=s.template_evidence AND j.approved_by IS NOT NULL AND j.state='succeeded'
   AND d.tool=s.tool AND d.commit_lease IS NOT NULL AND d.body->'recorded_evidence'=s.template_evidence
 )
$$;
REVOKE ALL ON FUNCTION sal_ops.scheduled_finance_snapshot(uuid,text),sal_ops.scheduled_finance_pinned(uuid,text,uuid)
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
   AND (j.delivery_tool<>'workspace_operations' OR sal_ops.scheduled_finance_pinned(w,j.category,p.id))
   AND (j.delivery_tool<>'git_revision' OR NOT EXISTS(
    SELECT FROM sal_ops.job_events WHERE workspace_id=w AND event='hosted_evidence_claim'
    AND detail->>'event'='schedule' AND recorded_at>clock_timestamp()-interval '90 minutes'))
   AND NOT sal_ops.recurring_category_has_blocking_job(w,j.category)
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
  payload:=CASE WHEN item.delivery_tool='workspace_operations'
   THEN sal_ops.scheduled_finance_snapshot(w,item.category)
   ELSE sal_ops.database_scheduled_source(item.category,item.delivery_tool,item.evidence) END;
  IF payload IS NULL OR NOT EXISTS(SELECT FROM sal_ops.service_evidence_policies p
   JOIN sal_ops.activation_envelopes e ON e.workspace_id=p.workspace_id
   WHERE p.id=item.id AND p.revoked_at IS NULL AND p.expires_at>clock_timestamp()
    AND e.revoked_at IS NULL AND e.expires_at>clock_timestamp())
   OR NOT EXISTS(SELECT FROM sal_ops.jobs WHERE id=v_job AND state='running' AND lease_id=lease AND lease_until>clock_timestamp())
  THEN
   UPDATE sal_ops.jobs SET state='failed',lease_id=NULL,lease_until=NULL,updated_at=clock_timestamp() WHERE id=v_job;
   INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
   VALUES(w,v_job,'evidence_attempt_failure',jsonb_build_object('reason','database_fallback_source_unavailable','attempt',1));
   -- A failed policy stays authorized for its unspent outputs, but ceases
   -- competing for every subsequent dispatch while its source recovers.
   -- Match the successful route's spacing without extending the grant.
   UPDATE sal_ops.service_evidence_policies
   SET next_due=greatest(next_due,least(expires_at,clock_timestamp()+interval '55 minutes'))
   WHERE workspace_id=w AND id=item.id AND revoked_at IS NULL AND remaining>0
    AND expires_at>clock_timestamp();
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

CREATE OR REPLACE FUNCTION sal_ops.verify_database_evidence_fallback(p_slug text)
RETURNS integer LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE x record; verified int:=0; expected jsonb;
BEGIN
 FOR x IN
  SELECT j.workspace_id,j.id,j.category,j.evidence,j.delivery_tool,d.body,e.detail->>'run_id' run_id
  FROM sal_ops.workspaces w JOIN sal_ops.jobs j ON j.workspace_id=w.id
  JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category)=(j.workspace_id,j.id,j.category)
  JOIN sal_ops.job_events e ON e.workspace_id=w.id AND e.job_id=j.id AND e.event='database_scheduled_claim'
  JOIN cron.job_run_details r ON r.runid::text=e.detail->>'run_id' AND r.status='succeeded'
  JOIN cron.job c ON c.jobid=r.jobid AND c.jobname='swapnil-ai-labs-database-evidence-fallback'
  WHERE w.slug=p_slug AND j.state='succeeded' AND j.service_policy_id IS NOT NULL
   AND sal_ops.service_evidence_template_supported(j.category,j.delivery_tool,j.evidence)
   AND (j.delivery_tool<>'workspace_operations' OR (
     sal_ops.scheduled_finance_pinned(j.workspace_id,j.category,j.service_policy_id)
     AND e.detail->>'policy_id'=j.service_policy_id::text AND e.detail->>'actor'=r.username::text
     AND j.request_key='db-cron:'||r.runid||':'||j.category
     AND e.recorded_at BETWEEN r.start_time AND d.stored_at
     AND jsonb_typeof(d.body->'source_evidence')='object'
     AND d.body->'source_evidence'=sal_ops.scheduled_finance_snapshot(j.workspace_id,j.category)))
   AND d.tool=j.delivery_tool
   AND e.detail->>'lease'=d.commit_lease::text AND d.stored_at BETWEEN r.start_time AND r.end_time
   AND d.body->'recorded_evidence'=j.evidence
   AND NOT EXISTS(SELECT FROM sal_ops.verified_scheduled_evidence v WHERE v.workspace_id=w.id AND v.job_id=j.id)
  ORDER BY d.stored_at LIMIT 4
 LOOP
  expected:=CASE WHEN x.delivery_tool='workspace_operations'
   THEN sal_ops.scheduled_finance_snapshot(x.workspace_id,x.category)
   ELSE sal_ops.database_scheduled_source(x.category,x.delivery_tool,x.evidence) END;
  IF expected IS NULL OR expected IS DISTINCT FROM x.body->'source_evidence'
  THEN CONTINUE; END IF;
  INSERT INTO sal_ops.verified_scheduled_evidence(workspace_id,job_id,category,run_id,provenance)
  VALUES(x.workspace_id,x.id,x.category,'9'||lpad(x.run_id,18,'0')||':1','database_schedule') ON CONFLICT DO NOTHING;
  IF FOUND THEN verified:=verified+1; END IF;
 END LOOP;
 RETURN verified;
END $$;

COMMIT;
