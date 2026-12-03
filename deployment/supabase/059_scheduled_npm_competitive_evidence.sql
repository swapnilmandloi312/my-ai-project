BEGIN;

-- Keep the npm route fixed and reuse the approved, bounded request contract.
-- Encode the scope separator so a package cannot add a URL path segment.
CREATE FUNCTION sal_ops.scheduled_npm_point_url(
 p_category text,p_tool text,p_request jsonb,p_package integer
) RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT CASE WHEN p_category='competitive_intelligence' AND p_tool='npm_download_comparison'
   AND p_package IN (1,2) AND sal_ops.is_bounded_npm_comparison(p_request)
 THEN 'https://api.npmjs.org/downloads/point/'||(p_request->>'start')||':'||(p_request->>'end')||'/'||
  replace(replace(p_request->>CASE WHEN p_package=1 THEN 'first_package' ELSE 'second_package' END,
   '@','%40'),'/','%2F') END
$$;

CREATE FUNCTION sal_ops.normalize_scheduled_npm_point(p_request jsonb,p_package integer,p_response jsonb)
RETURNS bigint LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$
DECLARE name text;
BEGIN
 IF sal_ops.scheduled_npm_point_url('competitive_intelligence','npm_download_comparison',p_request,p_package) IS NULL
 THEN RETURN NULL; END IF;
 name:=p_request->>CASE WHEN p_package=1 THEN 'first_package' ELSE 'second_package' END;
 IF jsonb_typeof(p_response) IS DISTINCT FROM 'object'
    OR p_response->>'package' IS DISTINCT FROM name
    OR p_response->>'start' IS DISTINCT FROM p_request->>'start'
    OR p_response->>'end' IS DISTINCT FROM p_request->>'end'
    OR jsonb_typeof(p_response->'downloads') IS DISTINCT FROM 'number'
    OR (p_response->>'downloads' ~ '^[0-9]{1,16}$') IS DISTINCT FROM true
 THEN RETURN NULL; END IF;
 RETURN (p_response->>'downloads')::bigint;
END $$;

-- Only the administrator-owned fallback and verifier call this network path.
-- Two requests capped at 2.5 seconds each fit inside the existing 20s lease.
CREATE FUNCTION sal_ops.scheduled_npm_comparison(p_request jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE urls text[]; counts bigint[]:=ARRAY[]::bigint[]; response record; downloads bigint; i integer;
BEGIN
 urls:=ARRAY[
  sal_ops.scheduled_npm_point_url('competitive_intelligence','npm_download_comparison',p_request,1),
  sal_ops.scheduled_npm_point_url('competitive_intelligence','npm_download_comparison',p_request,2)];
 IF urls[1] IS NULL OR urls[2] IS NULL THEN RETURN NULL; END IF;
 PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','2500');
 FOR i IN 1..2 LOOP
  SELECT * INTO response FROM sal_github_http.http(('GET',urls[i],
   ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Database-Scheduler')],NULL,NULL)::sal_github_http.http_request);
  IF response.status IS DISTINCT FROM 200 OR octet_length(response.content)>65536 THEN RETURN NULL; END IF;
  downloads:=sal_ops.normalize_scheduled_npm_point(p_request,i,response.content::jsonb);
  IF downloads IS NULL THEN RETURN NULL; END IF;
  counts:=array_append(counts,downloads);
 END LOOP;
 RETURN jsonb_build_object('deliverable_type','npm_download_comparison','source','npm registry download counts',
  'start',p_request->>'start','end',p_request->>'end',
  'first',jsonb_build_object('package',p_request->>'first_package','downloads',counts[1],'source_url',urls[1]),
  'second',jsonb_build_object('package',p_request->>'second_package','downloads',counts[2],'source_url',urls[2]),
  'first_minus_second_downloads',counts[1]-counts[2],
  'scope','Registry downloads for the exact reviewed window; not unique users, adoption or market share.');
EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION sal_ops.scheduled_npm_point_url(text,text,jsonb,integer),
 sal_ops.normalize_scheduled_npm_point(jsonb,integer,jsonb), sal_ops.scheduled_npm_comparison(jsonb)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE OR REPLACE FUNCTION sal_ops.service_evidence_template_supported(p_category text,p_tool text,p_request jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT coalesce(
  (p_tool='git_revision' AND p_category IN ('engineering','architecture','automation','backend',
   'devops','frontend','quality','technical_writing')
   AND p_request=jsonb_build_object('source_revision',p_request->>'source_revision')
   AND p_request->>'source_revision' ~ '^[0-9a-f]{40}$')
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
     OR (category='competitive_intelligence' AND delivery_tool IS NOT DISTINCT FROM 'npm_download_comparison')))
 );

COMMIT;
