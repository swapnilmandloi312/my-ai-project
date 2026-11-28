BEGIN;
CREATE OR REPLACE FUNCTION public.sal_approve_readonly_evidence_batch(p_slug text,p_jobs uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; who uuid:=auth.uid(); job_id uuid; approved jsonb:='[]'::jsonb;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=who AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 IF p_jobs IS NULL OR cardinality(p_jobs) NOT BETWEEN 1 AND 8 OR array_ndims(p_jobs)<>1 OR
   (SELECT count(DISTINCT id) FROM unnest(p_jobs) AS ids(id))<>cardinality(p_jobs)
 THEN RAISE EXCEPTION 'select one to eight distinct job IDs'; END IF;
 PERFORM 1 FROM sal_ops.job_limits WHERE workspace_id=w FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'workspace controls missing'; END IF;

 FOR job_id IN SELECT id FROM unnest(p_jobs) AS ids(id) ORDER BY id LOOP
  PERFORM 1 FROM sal_ops.jobs j WHERE j.workspace_id=w AND j.id=job_id
   AND j.state='pending' AND j.approved_by IS NULL AND j.attempts=0
   AND j.delivery_tool IN ('git_revision','workspace_operations','crossref_doi','world_bank_indicator')
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'batch contains an ineligible job'; END IF;
  approved:=approved || jsonb_build_array(sal_ops.job_command(p_slug,'approve',jsonb_build_object('id',job_id)));
  INSERT INTO sal_ops.job_events(workspace_id,job_id,event,detail)
  VALUES(w,job_id,'batch_approval',jsonb_build_object('batch_size',cardinality(p_jobs)));
 END LOOP;
 RETURN approved;
END $$;

CREATE OR REPLACE FUNCTION public.sal_pending_evidence_approvals(p_slug text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid;
BEGIN
 SELECT s.id INTO w FROM sal_ops.workspaces s JOIN sal_ops.members m ON m.workspace_id=s.id
 WHERE s.slug=p_slug AND m.user_id=auth.uid() AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 RETURN COALESCE((
 SELECT jsonb_agg(to_jsonb(j) ORDER BY j.created_at,j.id)
 FROM (
  SELECT id,category,delivery_tool,created_at,
   CASE delivery_tool WHEN 'git_revision' THEN evidence->>'source_revision'
    WHEN 'crossref_doi' THEN evidence->>'doi'
    WHEN 'world_bank_indicator' THEN concat(evidence->>'country',' · ',evidence->>'indicator',
      ' · ',evidence->>'start_year','–',evidence->>'end_year')
    ELSE 'Workspace operations snapshot' END AS scope
  FROM sal_ops.jobs WHERE workspace_id=w AND state='pending' AND approved_by IS NULL AND attempts=0
   AND delivery_tool IN ('git_revision','workspace_operations','crossref_doi','world_bank_indicator')
  ORDER BY created_at,id LIMIT 100
 ) j),'[]'::jsonb);
END $$;
COMMIT;
