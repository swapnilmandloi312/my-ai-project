BEGIN;
CREATE OR REPLACE FUNCTION public.sal_submit_evidence_job(p_slug text,p_category text,p_key text,p_refs jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; who uuid:=auth.uid(); tool text; j sal_ops.jobs%ROWTYPE;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=who AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 tool:=CASE
  WHEN p_category='competitive_intelligence' AND sal_ops.is_bounded_npm_comparison(p_refs)
   THEN 'npm_download_comparison'
  WHEN p_category IN ('market_research','data_engineering','model_eval')
   AND p_refs=jsonb_build_object('country',p_refs->'country','indicator',p_refs->'indicator',
     'start_year',p_refs->'start_year','end_year',p_refs->'end_year')
   AND jsonb_typeof(p_refs->'country')='string' AND p_refs->>'country' ~ '^[A-Z]{3}$'
   AND jsonb_typeof(p_refs->'indicator')='string'
   AND p_refs->>'indicator' IN ('SP.POP.TOTL','IT.NET.USER.ZS','NY.GDP.PCAP.CD')
   AND CASE WHEN jsonb_typeof(p_refs->'start_year')='number' AND jsonb_typeof(p_refs->'end_year')='number'
         AND p_refs->>'start_year' ~ '^[0-9]{4}$' AND p_refs->>'end_year' ~ '^[0-9]{4}$'
        THEN (p_refs->>'start_year')::int>=1960 AND (p_refs->>'end_year')::int<=2100
         AND (p_refs->>'end_year')::int-(p_refs->>'start_year')::int BETWEEN (CASE WHEN p_category='model_eval' THEN 7 ELSE 0 END) AND 9
        ELSE false END THEN CASE p_category WHEN 'data_engineering' THEN 'world_bank_quality'
                              WHEN 'model_eval' THEN 'world_bank_forecast'
                              ELSE 'world_bank_indicator' END
  WHEN p_category='research' AND p_refs=jsonb_build_object('doi',p_refs->>'doi')
   AND jsonb_typeof(p_refs->'doi')='string' AND length(p_refs->>'doi')<=180
   AND (p_refs->>'doi') ~* '^10\.[0-9]{4,9}/[-._;()/:A-Z0-9]+$' THEN 'crossref_doi'
  WHEN p_category IN ('ceo','security','privacy','compliance','it_ops','observability','incident_response','integration','hr_ops','recruiting','legal_ops','procurement','knowledge_ops','product','finance','finance_ops','sales_ops','growth','lead_research','partnership','customer_success','support_ops') AND p_refs='{"snapshot":"workspace"}'::jsonb THEN 'workspace_operations'
  WHEN p_category IN ('engineering','technical_writing','architecture','automation','backend','devops','frontend','quality') THEN 'git_revision'
  WHEN p_category IN ('research','market_research','competitive_intelligence') AND NOT (p_refs ? 'doi')
   AND NOT (p_category='market_research' AND p_refs ?| ARRAY['country','indicator','start_year','end_year'])
   AND NOT (p_category='competitive_intelligence' AND p_refs ?| ARRAY['first_package','second_package','start','end'])
   THEN 'research_export'
  WHEN p_category IN ('marketing_analytics','observability','data_engineering')
   AND NOT (p_category='data_engineering' AND p_refs ?| ARRAY['country','indicator','start_year','end_year'])
   THEN 'analytics_export'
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

 IF j.category IN ('hr_ops','recruiting','legal_ops','procurement','knowledge_ops') THEN
  RETURN sal_ops.admin_operations_evidence(p_id,p_lease);
 END IF;
 IF j.category IN ('product','finance','finance_ops') THEN
  RETURN sal_ops.product_finance_evidence(p_id,p_lease);
 END IF;
 IF j.category IN ('sales_ops','growth','lead_research','partnership','customer_success','support_ops') THEN
  RETURN sal_ops.sales_department_evidence(p_id,p_lease);
 END IF;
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
COMMIT;
