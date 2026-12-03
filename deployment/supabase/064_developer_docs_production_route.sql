BEGIN;

-- The fixed public GitHub source introduced by 061 is exposed only through
-- leased, reviewed jobs. Release scope, policy grants and budgets live elsewhere.
CREATE FUNCTION sal_ops.is_developer_docs_request(p_category text,p_tool text,p_request jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(p_category='developer_relations' AND p_tool='developer_docs_manifest'
  AND jsonb_typeof(p_request->'source_revision')='string'
  AND p_request=jsonb_build_object('source_revision',p_request->'source_revision')
  AND p_request->>'source_revision' ~ '^[0-9a-f]{40}$',false)
$$;

REVOKE ALL ON FUNCTION sal_ops.is_developer_docs_request(text,text,jsonb)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;


ALTER TABLE sal_ops.jobs DROP CONSTRAINT jobs_delivery_tool_check,
 ADD CONSTRAINT jobs_delivery_tool_check CHECK (delivery_tool IN
 ('git_revision','research_export','analytics_export','document_export','workspace_operations','crossref_doi','world_bank_indicator','npm_download_comparison','world_bank_quality','world_bank_forecast','developer_docs_manifest'));
ALTER TABLE sal_ops.agent_deliverables DROP CONSTRAINT agent_deliverables_tool_check,
 ADD CONSTRAINT agent_deliverables_tool_check CHECK (tool IN
 ('git_revision','research_export','analytics_export','document_export','workspace_operations','crossref_doi','world_bank_indicator','npm_download_comparison','world_bank_quality','world_bank_forecast','developer_docs_manifest'));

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
     OR (category='developer_relations' AND delivery_tool IS NOT DISTINCT FROM 'developer_docs_manifest')))
 );

CREATE OR REPLACE FUNCTION public.sal_submit_evidence_job(p_slug text,p_category text,p_key text,p_refs jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; who uuid:=auth.uid(); tool text; j sal_ops.jobs%ROWTYPE;
BEGIN
 SELECT m.workspace_id INTO w FROM sal_ops.members m JOIN sal_ops.workspaces s ON s.id=m.workspace_id
 WHERE s.slug=p_slug AND m.user_id=who AND m.role='founder';
 IF w IS NULL THEN RAISE EXCEPTION 'founder required' USING ERRCODE='42501'; END IF;
 tool:=CASE
  WHEN sal_ops.is_developer_docs_request(p_category,'developer_docs_manifest',p_refs)
   THEN 'developer_docs_manifest'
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
   AND j.delivery_tool IN ('git_revision','workspace_operations','crossref_doi','world_bank_indicator','npm_download_comparison','world_bank_quality','world_bank_forecast','developer_docs_manifest')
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
    WHEN 'developer_docs_manifest' THEN evidence->>'source_revision'
    WHEN 'crossref_doi' THEN evidence->>'doi'
    WHEN 'world_bank_indicator' THEN concat(evidence->>'country',' · ',evidence->>'indicator',
      ' · ',evidence->>'start_year','–',evidence->>'end_year')
    WHEN 'world_bank_quality' THEN concat('Quality audit · ',evidence->>'country',' · ',evidence->>'indicator',
      ' · ',evidence->>'start_year','–',evidence->>'end_year')
    WHEN 'world_bank_forecast' THEN concat('Forecast benchmark · ',evidence->>'country',' · ',evidence->>'indicator',
      ' · ',evidence->>'start_year','–',evidence->>'end_year')
    WHEN 'npm_download_comparison' THEN concat(evidence->>'first_package',' vs ',evidence->>'second_package',
      ' · ',evidence->>'start',' to ',evidence->>'end')
    ELSE 'Workspace operations snapshot' END AS scope
  FROM sal_ops.jobs WHERE workspace_id=w AND state='pending' AND approved_by IS NULL AND attempts=0
   AND delivery_tool IN ('git_revision','workspace_operations','crossref_doi','world_bank_indicator','npm_download_comparison','world_bank_quality','world_bank_forecast','developer_docs_manifest')
  ORDER BY created_at,id LIMIT 100
 ) j),'[]'::jsonb);
END $$;

-- Founder-approved manual template runs use the same bounded leased worker
-- pattern as the existing source adapters. Scheduled copies use the database
-- fallback and its separate provenance-checked verifier.
CREATE FUNCTION sal_ops.claim_developer_docs_job() RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT sal_ops.claim_evidence_job_for_tool('developer_docs_manifest')
$$;

CREATE FUNCTION sal_ops.leased_developer_docs_manifest(p_job uuid,p_lease uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE w uuid; refs jsonb;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=sal_ops.bound_worker_slug();
 SELECT j.evidence INTO refs FROM sal_ops.jobs j
 JOIN sal_ops.agent_controls a ON a.workspace_id=j.workspace_id AND a.category=j.category
 JOIN sal_ops.job_limits l ON l.workspace_id=j.workspace_id
 JOIN sal_ops.spend_limits s ON s.workspace_id=j.workspace_id
 WHERE j.workspace_id=w AND j.id=p_job AND j.lease_id=p_lease
   AND j.lease_until>clock_timestamp() AND j.state='running' AND j.approved_by IS NOT NULL
   AND NOT a.paused AND NOT l.stopped AND s.cap_microusd=0 AND s.reserved_microusd=0
   AND s.settled_microusd=0 AND sal_ops.evidence_policy_current(w,j.id)
   AND sal_ops.is_developer_docs_request(j.category,j.delivery_tool,j.evidence);
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN sal_ops.developer_docs_manifest(refs);
END $$;

REVOKE ALL ON FUNCTION sal_ops.claim_developer_docs_job(),sal_ops.leased_developer_docs_manifest(uuid,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
GRANT EXECUTE ON FUNCTION sal_ops.claim_developer_docs_job(),sal_ops.leased_developer_docs_manifest(uuid,uuid)
 TO sal_hourly_worker;

CREATE OR REPLACE FUNCTION sal_ops.service_evidence_template_supported(p_category text,p_tool text,p_request jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(
  (p_tool='git_revision' AND p_category IN ('engineering','architecture','automation','backend',
   'devops','frontend','quality','technical_writing')
   AND p_request=jsonb_build_object('source_revision',p_request->>'source_revision')
   AND p_request->>'source_revision' ~ '^[0-9a-f]{40}$')
  OR sal_ops.is_developer_docs_request(p_category,p_tool,p_request)
  OR sal_ops.scheduled_npm_point_url(p_category,p_tool,p_request,1) IS NOT NULL
  OR sal_ops.public_evidence_url(p_category,p_tool,p_request) IS NOT NULL,false)
  OR sal_ops.is_world_bank_analysis(p_category,p_tool,p_request)
$$;

CREATE OR REPLACE FUNCTION sal_ops.database_scheduled_source(p_category text, p_tool text, p_request jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE url text; response record; max_tries int; i int;
BEGIN
 IF NOT sal_ops.service_evidence_template_supported(p_category,p_tool,p_request) THEN RETURN NULL; END IF;
 IF p_tool='developer_docs_manifest' THEN
  RETURN sal_ops.developer_docs_manifest(p_request);
 END IF;
 IF p_tool='npm_download_comparison' THEN
  RETURN sal_ops.scheduled_npm_comparison(p_request);
 END IF;
 IF p_tool='git_revision' THEN
  RETURN sal_ops.database_pilot_source(p_category,p_request->>'source_revision');
 END IF;
 IF sal_ops.is_world_bank_analysis(p_category,p_tool,p_request) THEN
  RETURN sal_ops.project_world_bank_analysis(p_category,p_tool,p_request,
   sal_ops.database_scheduled_source('market_research','world_bank_indicator',p_request));
 END IF;
 url:=sal_ops.public_evidence_url(p_category,p_tool,p_request);
 -- Only the fixed World Bank read is retried. Both attempts together
 -- remain below the scheduled worker's 20-second lease.
 max_tries:=CASE WHEN p_tool='world_bank_indicator' THEN 2 ELSE 1 END;
 FOR i IN 1..max_tries LOOP
  BEGIN
   PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS',CASE WHEN i=1 THEN '2500' ELSE '5000' END);
   SELECT * INTO response FROM sal_github_http.http(('GET',url,
    ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Database-Scheduler')],NULL,NULL)::sal_github_http.http_request);
  EXCEPTION WHEN external_routine_exception OR SQLSTATE 'XX000' THEN
   IF i=max_tries THEN RETURN NULL; END IF;
   CONTINUE;
  END;
  IF response.status IN (502,503,504) AND i<max_tries THEN CONTINUE; END IF;
  IF response.status IS DISTINCT FROM 200 OR octet_length(response.content)>2097152 THEN RETURN NULL; END IF;
  RETURN sal_ops.normalize_public_evidence(p_category,p_tool,p_request,response.content::jsonb);
 END LOOP;
 RETURN NULL;
EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN RETURN NULL;
END $function$;

COMMIT;
