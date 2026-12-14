BEGIN;

-- Category memory advances on every verified cycle. Resolve objective-specific
-- history from its stable review and receipt IDs even after the pointer advances.
CREATE FUNCTION sal_ops.readiness_memory_sources(p_workspace uuid)
RETURNS TABLE(category text, sources jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 WITH reviewed AS (
  SELECT r.task_id,r.job_id,v.category,v.run_id,v.verified_at,r.summary
  FROM sal_ops.company_task_reviews r
  JOIN sal_ops.research_readiness_claims c USING(workspace_id,task_id,job_id)
  JOIN sal_ops.verified_scheduled_evidence v USING(workspace_id,job_id)
  JOIN sal_ops.tasks t USING(workspace_id,task_id)
  WHERE r.workspace_id=p_workspace AND t.status='completed' AND t.category=v.category
   AND v.provenance='database_schedule' AND v.run_id=r.summary->>'run_id'
   AND v.verified_at <= r.reviewed_at
 ), brief AS (
  SELECT b.run_id,market.run_id AS market_run
  FROM sal_ops.run_reports b
  JOIN reviewed citation ON citation.task_id='ceo-readiness-citation' AND citation.category='research'
   AND b.summary->'citation'=citation.summary
  JOIN reviewed market ON market.task_id='ceo-readiness-market' AND market.category='market_research'
   AND b.summary->'india_internet_use_baseline'=market.summary
  WHERE b.workspace_id=p_workspace AND b.source='database_cron' AND b.category='ceo'
   AND b.scope='actual_operations' AND b.status='success' AND b.run_id='ceo-readiness-source-brief'
   AND b.summary->>'kind'='ai_readiness_source_brief'
 )
 SELECT r.category,jsonb_agg(jsonb_build_object(
  'brief_run_id',b.run_id,'task_id',r.task_id,'job_id',r.job_id,'run_id',r.run_id,
  'verified_at',r.verified_at,'facts',r.summary->'facts'
 ) ORDER BY r.task_id)
 FROM reviewed r CROSS JOIN brief b
 WHERE r.task_id IN ('ceo-readiness-citation','ceo-readiness-market')
 OR (r.task_id='ceo-readiness-market-refresh' AND r.category='market_research'
     AND r.summary#>>'{facts,prior_run_id}'=b.market_run
     AND split_part(r.run_id,':',1)<>split_part(b.market_run,':',1)
     AND EXISTS (SELECT FROM sal_ops.company_task_dependencies d
      WHERE d.workspace_id=p_workspace AND d.task_id=r.task_id
       AND d.prerequisite_task_id='ceo-readiness-brief'))
 GROUP BY r.category
$$;
REVOKE ALL ON FUNCTION sal_ops.readiness_memory_sources(uuid)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE OR REPLACE FUNCTION public.sal_read_verified_company_memory(p_slug text)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; memory jsonb;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m
 JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=auth.uid() AND m.role IN ('founder','operator');
 IF w IS NULL THEN RAISE EXCEPTION 'memory access denied' USING ERRCODE='42501'; END IF;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'category',v.category,'source_job_id',v.job_id,'source_kind','verified_scheduled_evidence',
  'run_id',v.run_id,'provenance',v.provenance,'verified_at',v.verified_at,
  'stale',v.verified_at<statement_timestamp()-interval '72 hours'
 ) || CASE WHEN h.sources IS NULL THEN '{}'::jsonb
      ELSE jsonb_build_object('readiness_sources',h.sources) END ORDER BY v.category),'[]'::jsonb) INTO memory
 FROM sal_ops.verified_company_memory m
 JOIN sal_ops.verified_scheduled_evidence v ON (v.workspace_id,v.job_id)=(m.workspace_id,m.source_job_id)
 LEFT JOIN sal_ops.readiness_memory_sources(w) h ON h.category=v.category
 WHERE m.workspace_id=w;
 RETURN memory;
END $$;
COMMIT;
