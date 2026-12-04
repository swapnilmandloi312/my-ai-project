BEGIN;

CREATE OR REPLACE FUNCTION sal_ops.database_scheduled_source(p_category text, p_tool text, p_request jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog'
AS $function$
DECLARE url text; response record; max_tries int; i int;
BEGIN
 IF NOT sal_ops.service_evidence_template_supported(p_category,p_tool,p_request) THEN RETURN NULL; END IF;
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
