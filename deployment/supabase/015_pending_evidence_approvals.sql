BEGIN;
CREATE FUNCTION public.sal_pending_evidence_approvals(p_slug text)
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
    WHEN 'crossref_doi' THEN evidence->>'doi' ELSE 'Workspace operations snapshot' END AS scope
  FROM sal_ops.jobs WHERE workspace_id=w AND state='pending' AND approved_by IS NULL AND attempts=0
   AND delivery_tool IN ('git_revision','workspace_operations','crossref_doi')
  ORDER BY created_at,id LIMIT 100
 ) j),'[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.sal_pending_evidence_approvals(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION public.sal_pending_evidence_approvals(text) TO authenticated;
COMMIT;
