BEGIN;

-- Administrator-verifiable Developer Relations evidence for one pinned public
-- repository. This adapter is intentionally not admitted to the scheduler:
-- a reviewed template must exist before a later release wires it to a tool.
CREATE FUNCTION sal_ops.developer_docs_manifest(p_request jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE
 revision text; path text; url text; payload jsonb; response record;
 items jsonb:='[]'::jsonb;
 paths constant text[]:=ARRAY['README.md','CONTRIBUTING.md','docs/RELAY_QUICKSTART.md','docs/WORK_RELAY.md'];
 api_base constant text:='https://api.github.com/repos/swapnilmandloi312/my-ai-project/contents/';
 page_base constant text:='https://github.com/swapnilmandloi312/my-ai-project/blob/';
BEGIN
 IF jsonb_typeof(p_request) IS DISTINCT FROM 'object'
 OR p_request IS DISTINCT FROM jsonb_build_object('source_revision',p_request->'source_revision')
 OR jsonb_typeof(p_request->'source_revision') IS DISTINCT FROM 'string'
 OR (p_request->>'source_revision' ~ '^[0-9a-f]{40}$') IS DISTINCT FROM true
 THEN RETURN NULL; END IF;
 revision:=p_request->>'source_revision';
 PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','2500');
 FOREACH path IN ARRAY paths LOOP
  url:=api_base||path||'?ref='||revision;
  SELECT * INTO response FROM sal_github_http.http(('GET',url,
   ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Database-Scheduler')],NULL,NULL)::sal_github_http.http_request);
  IF response.status IS DISTINCT FROM 200 OR octet_length(response.content)>262144
  THEN RETURN NULL; END IF;
  payload:=response.content::jsonb;
  IF jsonb_typeof(payload) IS DISTINCT FROM 'object'
  OR payload->>'type' IS DISTINCT FROM 'file'
  OR payload->>'path' IS DISTINCT FROM path
  OR (payload->>'sha' ~ '^[0-9a-f]{40}$') IS DISTINCT FROM true
  OR jsonb_typeof(payload->'size') IS DISTINCT FROM 'number'
  OR (payload->>'size' ~ '^[1-9][0-9]{0,5}$') IS DISTINCT FROM true
  THEN RETURN NULL; END IF;
  IF (payload->>'size')::integer>131072 THEN RETURN NULL; END IF;
  items:=items||jsonb_build_array(jsonb_build_object('path',path,'blob_sha',payload->>'sha',
   'size_bytes',(payload->>'size')::integer,'source_url',page_base||revision||'/'||path));
 END LOOP;
 RETURN jsonb_build_object('deliverable_type','developer_docs_manifest',
  'repository','swapnilmandloi312/my-ai-project','source_revision',revision,'documents',items,
  'scope','Selected public onboarding and Relay docs at a pinned commit; no publication, content quality, or tutorial execution is inferred.');
EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION sal_ops.developer_docs_manifest(jsonb)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
