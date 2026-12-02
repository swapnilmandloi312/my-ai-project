BEGIN;

-- Keep hosted provenance alongside the lease, without treating a worker claim
-- or a runner's self-reported event as independent acceptance.
CREATE FUNCTION sal_ops.claim_hosted_github_evidence(p_run text,p_event text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE j jsonb; job_id uuid;
BEGIN
 IF p_run IS NULL OR p_run !~ '^[0-9]{1,20}:[0-9]{1,6}$'
 OR p_event IS NULL OR p_event NOT IN ('schedule','workflow_dispatch')
 THEN RAISE EXCEPTION 'invalid hosted invocation'; END IF;
 j:=sal_ops.claim_github_evidence_job();
 IF j IS NULL THEN RETURN NULL; END IF;
 job_id:=(j->>'id')::uuid;
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 SELECT q.workspace_id,q.id,'hosted_evidence_claim',
  jsonb_build_object('run',p_run,'event',p_event,'lease',q.lease_id,'attempt',q.attempts)
 FROM sal_ops.jobs q WHERE q.id=job_id;
 RETURN j;
END $$;
REVOKE ALL ON FUNCTION sal_ops.claim_hosted_github_evidence(text,text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION sal_ops.claim_hosted_github_evidence(text,text) TO sal_hourly_worker;

CREATE FUNCTION sal_ops.collect_service_activation_health(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; stamp timestamptz:=clock_timestamp(); lim sal_ops.job_limits%ROWTYPE;
        metrics jsonb; run_key text; recovered int;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 WITH expired AS (
  UPDATE sal_ops.jobs q SET
   state=CASE WHEN p.revoked_at IS NOT NULL OR p.expires_at<=stamp THEN 'cancelled'
              WHEN q.attempts>=3 THEN 'failed' ELSE 'queued' END,
   available_at=stamp+make_interval(secs=>power(2,q.attempts)::int),
   lease_id=NULL,lease_until=NULL,updated_at=stamp
  FROM sal_ops.service_evidence_policies p
  WHERE p.workspace_id=w AND q.workspace_id=w AND q.service_policy_id=p.id
   AND NOT lim.stopped
   AND (q.state='running' AND q.lease_until<=stamp
        OR q.state IN ('running','queued') AND (p.revoked_at IS NOT NULL OR p.expires_at<=stamp))
  RETURNING q.id,q.state,q.attempts,q.available_at
 )
 INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
 SELECT w,id,'service_recovery',jsonb_build_object('state',state,'attempt',attempts,
  'retry_at',CASE WHEN state='queued' THEN available_at END,
  'reason',CASE WHEN state='cancelled' THEN 'authority_ended' ELSE 'lease_expired' END)
 FROM expired;
 GET DIAGNOSTICS recovered=ROW_COUNT;

 SELECT jsonb_build_object('kind','service_activation_health','stopped',lim.stopped,
  'recovered_jobs',recovered,'attempts_remaining',greatest(0,lim.attempt_limit-lim.attempts_used),
  'active_policies',count(*) FILTER(WHERE p.revoked_at IS NULL AND p.expires_at>stamp AND p.remaining>0),
  'overdue_policies',count(*) FILTER(WHERE p.revoked_at IS NULL AND p.expires_at>stamp AND p.remaining>0
     AND p.next_due<stamp-interval '90 minutes'),
  'settled_microusd',(SELECT settled_microusd FROM sal_ops.spend_limits WHERE workspace_id=w),
  'observed_at',stamp) INTO metrics
 FROM sal_ops.service_evidence_policies p WHERE p.workspace_id=w;
 run_key:='service-activation-'||to_char(stamp AT TIME ZONE 'UTC','YYYYMMDD-HH24');
 INSERT INTO sal_ops.run_reports(workspace_id,source,run_id,category,status,scope,summary,observed_at,completed_at)
 VALUES(w,'database_cron',run_key,NULL,
  CASE WHEN lim.stopped THEN 'blocked' WHEN recovered>0 OR (metrics->>'overdue_policies')::int>0 THEN 'partial' ELSE 'success' END,
  'actual_operations',metrics,stamp,stamp)
 ON CONFLICT(workspace_id,source,run_id) DO UPDATE SET status=EXCLUDED.status,
  summary=EXCLUDED.summary,observed_at=EXCLUDED.observed_at,completed_at=EXCLUDED.completed_at;
 RETURN metrics;
END $$;
REVOKE ALL ON FUNCTION sal_ops.collect_service_activation_health(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
