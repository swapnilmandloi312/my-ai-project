-- CEO briefs are read-only. A founder can turn a recommended template into
-- one pending job per brief, with the normal independent approval still required.
BEGIN;
CREATE OR REPLACE FUNCTION public.sal_submit_evidence_job(p_slug text,p_category text,p_key text,p_refs jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; who uuid:=auth.uid(); tool text; j sal_ops.jobs%ROWTYPE;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=who AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 tool:=CASE
  WHEN p_category='research' AND p_refs=jsonb_build_object('doi',p_refs->>'doi')
   AND jsonb_typeof(p_refs->'doi')='string' AND length(p_refs->>'doi')<=180
   AND (p_refs->>'doi') ~* '^10\.[0-9]{4,9}/[-._;()/:A-Z0-9]+$' THEN 'crossref_doi'
  WHEN p_category IN ('ceo','security','privacy','compliance','it_ops','observability','incident_response','integration') AND p_refs='{"snapshot":"workspace"}'::jsonb THEN 'workspace_operations'
  WHEN p_category IN ('engineering','technical_writing','architecture','automation','backend','devops','frontend','quality') THEN 'git_revision'
  WHEN p_category IN ('research','market_research','competitive_intelligence') AND NOT (p_refs ? 'doi') THEN 'research_export'
  WHEN p_category IN ('marketing_analytics','observability','data_engineering') THEN 'analytics_export'
  WHEN p_category IN ('knowledge_ops','compliance','content_strategy') THEN 'document_export'
 END;
 IF tool IS NULL OR jsonb_typeof(p_refs) IS DISTINCT FROM 'object'
    OR p_refs='{}'::jsonb OR octet_length(p_refs::text)>8192 THEN
  RAISE EXCEPTION 'invalid evidence request';
 END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,evidence,delivery_tool)
 VALUES(w,p_category,p_key,who,p_refs,tool) ON CONFLICT(workspace_id,request_key) DO NOTHING
 RETURNING * INTO j;
 IF NOT FOUND THEN
  SELECT * INTO STRICT j FROM sal_ops.jobs WHERE workspace_id=w AND request_key=p_key;
  IF j.category IS DISTINCT FROM p_category OR j.delivery_tool IS DISTINCT FROM tool
     OR j.evidence IS DISTINCT FROM p_refs THEN RAISE EXCEPTION 'request key conflict'; END IF;
 END IF;
 RETURN j.id;
END $$;

CREATE OR REPLACE FUNCTION sal_ops.operations_evidence(p_id uuid,p_lease uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; j sal_ops.jobs%ROWTYPE; payload jsonb;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT q.* INTO j FROM sal_ops.jobs q
 JOIN sal_ops.job_limits l ON l.workspace_id=q.workspace_id
 JOIN sal_ops.agent_controls a ON a.workspace_id=q.workspace_id AND a.category=q.category
 WHERE q.workspace_id=w AND q.id=p_id AND q.lease_id=p_lease AND q.lease_until>statement_timestamp()
 AND q.state='running' AND q.approved_by IS NOT NULL AND q.delivery_tool='workspace_operations'
 AND NOT l.stopped AND NOT a.paused;
 IF NOT FOUND THEN RAISE EXCEPTION 'active operations lease required' USING ERRCODE='42501'; END IF;

 CASE j.category
 WHEN 'ceo' THEN
  WITH active AS (
   SELECT category,count(*) total FROM sal_ops.jobs
   WHERE workspace_id=w AND state IN ('pending','queued','running')
   GROUP BY category
  ), latest AS (
   SELECT DISTINCT ON (prior.category) prior.category,prior.id AS template_id,d.stored_at
   FROM sal_ops.jobs prior
   JOIN sal_ops.agent_deliverables d ON d.workspace_id=prior.workspace_id AND d.job_id=prior.id AND d.category=prior.category
   JOIN sal_ops.agent_controls a ON a.workspace_id=prior.workspace_id AND a.category=prior.category
   LEFT JOIN active ON active.category=prior.category
   WHERE prior.workspace_id=w AND prior.category<>'ceo' AND prior.state='succeeded'
   AND prior.approved_by IS NOT NULL AND NOT a.paused AND active.category IS NULL
   AND prior.delivery_tool IN ('git_revision','workspace_operations','crossref_doi')
   ORDER BY prior.category,d.stored_at DESC,prior.id
  ), proposed AS (
   SELECT * FROM latest ORDER BY stored_at,category,template_id LIMIT 5
  )
  SELECT jsonb_build_object('kind','ceo_delegation_brief',
   'active_jobs_by_category',coalesce((SELECT jsonb_object_agg(category,total) FROM active),'{}'::jsonb),
   'proposals',coalesce((SELECT jsonb_agg(
    jsonb_build_object('category',category,'template_job_id',template_id,'last_delivered_at',stored_at)
    ORDER BY stored_at,category,template_id) FROM proposed),'[]'::jsonb),
   'remaining_attempts',greatest(0,l.attempt_limit-l.attempts_used))
  INTO payload FROM sal_ops.job_limits l WHERE l.workspace_id=w;
 WHEN 'security' THEN
  SELECT jsonb_build_object('kind','execution_control_audit','workspace_stopped',l.stopped,
    'positive_spend_enabled',coalesce((SELECT enabled AND cap_microusd>0 FROM sal_ops.spend_limits WHERE workspace_id=w),false),
    'active_worker_bindings',(SELECT count(*) FROM sal_ops.worker_bindings WHERE workspace_id=w AND enabled),
    'unapproved_running',(SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND state='running' AND approved_by IS NULL))
  INTO payload FROM sal_ops.job_limits l WHERE l.workspace_id=w;
 WHEN 'privacy' THEN
  SELECT jsonb_build_object('kind','deliverable_access_review',
   'authenticated_direct_read',has_table_privilege('authenticated','sal_ops.agent_deliverables','SELECT'),
   'anonymous_index_access',has_function_privilege('anon','public.sal_agent_deliverable_index(text)','EXECUTE'),
   'stored_deliverables',count(*),'oldest_deliverable_at',min(stored_at))
  INTO payload FROM sal_ops.agent_deliverables WHERE workspace_id=w;
 WHEN 'compliance' THEN
  SELECT jsonb_build_object('kind','approval_traceability',
   'stored_deliverables',count(*),'with_approval',count(*) FILTER (WHERE q.approved_by IS NOT NULL),
   'with_success_event',count(*) FILTER (WHERE EXISTS (
     SELECT FROM sal_ops.job_events e WHERE e.workspace_id=w AND e.job_id=q.id AND e.event='succeeded')))
  INTO payload FROM sal_ops.agent_deliverables d JOIN sal_ops.jobs q ON q.id=d.job_id WHERE d.workspace_id=w;
 WHEN 'it_ops' THEN
  SELECT jsonb_build_object('kind','agent_control_inventory','total_agents',count(*),
   'paused_categories',coalesce(jsonb_agg(category ORDER BY category) FILTER (WHERE paused),'[]'::jsonb),
   'enabled_categories',coalesce(jsonb_agg(category ORDER BY category) FILTER (WHERE NOT paused),'[]'::jsonb))
  INTO payload FROM sal_ops.agent_controls WHERE workspace_id=w;
 WHEN 'observability' THEN
  SELECT jsonb_build_object('kind','queue_health_window','window_hours',24,
   'by_state',coalesce(jsonb_object_agg(state,total),'{}'::jsonb))
  INTO payload FROM (SELECT state,count(*) total FROM sal_ops.jobs WHERE workspace_id=w
   AND updated_at>=statement_timestamp()-interval '24 hours' GROUP BY state) q;
 WHEN 'incident_response' THEN
  SELECT jsonb_build_object('kind','queue_incident_triage','window_hours',24,
   'recent_failures',count(*) FILTER (WHERE state='failed' AND updated_at>=statement_timestamp()-interval '24 hours'),
   'expired_running_leases',count(*) FILTER (WHERE state='running' AND lease_until<=statement_timestamp()),
   'last_failure_at',max(updated_at) FILTER (WHERE state='failed'))
  INTO payload FROM sal_ops.jobs WHERE workspace_id=w;
 WHEN 'integration' THEN
  SELECT jsonb_build_object('kind','adapter_delivery_inventory','deliverables_by_tool',
   coalesce(jsonb_object_agg(tool,total),'{}'::jsonb))
  INTO payload FROM (SELECT tool,count(*) total FROM sal_ops.agent_deliverables WHERE workspace_id=w GROUP BY tool) d;
 ELSE RAISE EXCEPTION 'unsupported operations category';
 END CASE;
 RETURN payload || jsonb_build_object('observed_at',statement_timestamp(),'source','workspace_operations');
END $$;

CREATE FUNCTION public.sal_propose_ceo_delegation(p_slug text,p_brief uuid,p_template uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; who uuid:=auth.uid(); lim sal_ops.job_limits%ROWTYPE;
        template sal_ops.jobs%ROWTYPE; child sal_ops.jobs%ROWTYPE; request text;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=who AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT lim FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 SELECT * INTO template FROM sal_ops.jobs
 WHERE workspace_id=w AND id=p_template AND state='succeeded' AND approved_by IS NOT NULL
 AND category<>'ceo' AND delivery_tool IN ('git_revision','workspace_operations','crossref_doi');
 IF NOT FOUND THEN RAISE EXCEPTION 'approved live template required'; END IF;

 request:='ceo-delegation:'||p_brief||':'||p_template;
 SELECT * INTO child FROM sal_ops.jobs WHERE workspace_id=w AND request_key=request;
 IF FOUND THEN
  IF child.parent_id IS DISTINCT FROM p_brief OR child.category IS DISTINCT FROM template.category
     OR child.evidence IS DISTINCT FROM template.evidence
     OR child.delivery_tool IS DISTINCT FROM template.delivery_tool
  THEN RAISE EXCEPTION 'delegation key conflict'; END IF;
  RETURN child.id;
 END IF;

 IF lim.stopped OR lim.attempts_used>=lim.attempt_limit THEN
  RAISE EXCEPTION 'workspace stopped or out of attempts';
 END IF;
 IF NOT EXISTS (
  SELECT FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d
  ON d.workspace_id=j.workspace_id AND d.job_id=j.id AND d.category=j.category
  WHERE j.workspace_id=w AND j.id=p_brief AND j.category='ceo'
  AND j.state='succeeded' AND j.approved_by IS NOT NULL AND d.tool='workspace_operations'
  AND d.stored_at>=statement_timestamp()-interval '24 hours'
  AND d.body->'source_evidence'->>'kind'='ceo_delegation_brief'
  AND d.body->'source_evidence'->'proposals' @>
    jsonb_build_array(jsonb_build_object('category',template.category,'template_job_id',p_template))
 ) THEN RAISE EXCEPTION 'current CEO recommendation required'; END IF;
 IF NOT EXISTS (SELECT FROM sal_ops.agent_controls WHERE workspace_id=w AND category=template.category AND NOT paused)
 THEN RAISE EXCEPTION 'delegated category paused'; END IF;
 IF EXISTS (SELECT FROM sal_ops.jobs
            WHERE workspace_id=w AND category=template.category AND state IN ('pending','queued','running'))
 THEN RAISE EXCEPTION 'delegated category already has active work'; END IF;
 IF (SELECT count(*) FROM sal_ops.jobs WHERE workspace_id=w AND state IN ('pending','queued','running'))>=100
 THEN RAISE EXCEPTION 'queue full'; END IF;
 INSERT INTO sal_ops.jobs(workspace_id,category,request_key,parent_id,requested_by,evidence,delivery_tool)
 VALUES(w,template.category,request,p_brief,who,template.evidence,template.delivery_tool)
 RETURNING id INTO child.id;
 RETURN child.id;
END $$;
REVOKE ALL ON FUNCTION public.sal_propose_ceo_delegation(text,uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION public.sal_propose_ceo_delegation(text,uuid,uuid) TO authenticated;
COMMIT;
