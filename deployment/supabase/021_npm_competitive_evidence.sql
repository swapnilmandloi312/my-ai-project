BEGIN;
ALTER TABLE sal_ops.jobs DROP CONSTRAINT jobs_delivery_tool_check,
 ADD CONSTRAINT jobs_delivery_tool_check CHECK (delivery_tool IN
 ('git_revision','research_export','analytics_export','document_export','workspace_operations','crossref_doi','world_bank_indicator','npm_download_comparison'));
ALTER TABLE sal_ops.agent_deliverables DROP CONSTRAINT agent_deliverables_tool_check,
 ADD CONSTRAINT agent_deliverables_tool_check CHECK (tool IN
 ('git_revision','research_export','analytics_export','document_export','workspace_operations','crossref_doi','world_bank_indicator','npm_download_comparison'));

CREATE FUNCTION sal_ops.is_bounded_npm_comparison(p_refs jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE first_name text; second_name text; date_from text; date_to text;
BEGIN
 IF jsonb_typeof(p_refs) IS DISTINCT FROM 'object'
 OR p_refs IS DISTINCT FROM jsonb_build_object('first_package',p_refs->>'first_package',
   'second_package',p_refs->>'second_package','start',p_refs->>'start','end',p_refs->>'end') THEN
  RETURN false;
 END IF;
 first_name:=p_refs->>'first_package'; second_name:=p_refs->>'second_package';
 date_from:=p_refs->>'start'; date_to:=p_refs->>'end';
 IF first_name IS NULL OR second_name IS NULL OR date_from IS NULL OR date_to IS NULL
 OR first_name=second_name OR length(first_name)>214 OR length(second_name)>214
 OR first_name !~ '^(@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*$'
 OR second_name !~ '^(@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*$'
 OR date_from !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 OR date_to !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN
  RETURN false;
 END IF;
 RETURN date_to::date-date_from::date BETWEEN 0 AND 30;
EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN RETURN false;
END $$;
REVOKE ALL ON FUNCTION sal_ops.is_bounded_npm_comparison(jsonb)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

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
  WHEN p_category='market_research'
   AND p_refs=jsonb_build_object('country',p_refs->'country','indicator',p_refs->'indicator',
     'start_year',p_refs->'start_year','end_year',p_refs->'end_year')
   AND jsonb_typeof(p_refs->'country')='string' AND p_refs->>'country' ~ '^[A-Z]{3}$'
   AND jsonb_typeof(p_refs->'indicator')='string'
   AND p_refs->>'indicator' IN ('SP.POP.TOTL','IT.NET.USER.ZS','NY.GDP.PCAP.CD')
   AND CASE WHEN jsonb_typeof(p_refs->'start_year')='number' AND jsonb_typeof(p_refs->'end_year')='number'
         AND p_refs->>'start_year' ~ '^[0-9]{4}$' AND p_refs->>'end_year' ~ '^[0-9]{4}$'
        THEN (p_refs->>'start_year')::int>=1960 AND (p_refs->>'end_year')::int<=2100
         AND (p_refs->>'end_year')::int-(p_refs->>'start_year')::int BETWEEN 0 AND 9
        ELSE false END THEN 'world_bank_indicator'
  WHEN p_category='research' AND p_refs=jsonb_build_object('doi',p_refs->>'doi')
   AND jsonb_typeof(p_refs->'doi')='string' AND length(p_refs->>'doi')<=180
   AND (p_refs->>'doi') ~* '^10\.[0-9]{4,9}/[-._;()/:A-Z0-9]+$' THEN 'crossref_doi'
  WHEN p_category IN ('ceo','security','privacy','compliance','it_ops','observability','incident_response','integration') AND p_refs='{"snapshot":"workspace"}'::jsonb THEN 'workspace_operations'
  WHEN p_category IN ('engineering','technical_writing','architecture','automation','backend','devops','frontend','quality') THEN 'git_revision'
  WHEN p_category IN ('research','market_research','competitive_intelligence') AND NOT (p_refs ? 'doi')
   AND NOT (p_category='market_research' AND p_refs ?| ARRAY['country','indicator','start_year','end_year'])
   AND NOT (p_category='competitive_intelligence' AND p_refs ?| ARRAY['first_package','second_package','start','end'])
   THEN 'research_export'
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

CREATE FUNCTION sal_ops.claim_npm_evidence_job() RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT sal_ops.claim_evidence_job_for_tool('npm_download_comparison');
$$;
REVOKE ALL ON FUNCTION sal_ops.claim_npm_evidence_job()
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION sal_ops.claim_npm_evidence_job() TO sal_hourly_worker;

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
   AND j.delivery_tool IN ('git_revision','workspace_operations','crossref_doi','world_bank_indicator','npm_download_comparison')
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
    WHEN 'npm_download_comparison' THEN concat(evidence->>'first_package',' vs ',evidence->>'second_package',
      ' · ',evidence->>'start',' to ',evidence->>'end')
    ELSE 'Workspace operations snapshot' END AS scope
  FROM sal_ops.jobs WHERE workspace_id=w AND state='pending' AND approved_by IS NULL AND attempts=0
   AND delivery_tool IN ('git_revision','workspace_operations','crossref_doi','world_bank_indicator','npm_download_comparison')
  ORDER BY created_at,id LIMIT 100
 ) j),'[]'::jsonb);
END $$;
COMMIT;
