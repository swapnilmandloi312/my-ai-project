-- Disposable CI database only. Fixture data is not production evidence.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE ROLE sal_job_worker NOLOGIN;
CREATE ROLE sal_hourly_worker NOLOGIN;
CREATE SCHEMA sal_ops;
CREATE SCHEMA sal_github_http;
CREATE TYPE sal_github_http.http_header AS (field text,value text);
CREATE TYPE sal_github_http.http_request AS
 (method text,uri text,headers sal_github_http.http_header[],content_type text,content text);
CREATE SEQUENCE sal_github_http.fixture_calls;
CREATE FUNCTION sal_github_http.http_header(field text,value text)
RETURNS sal_github_http.http_header LANGUAGE sql AS $$
 SELECT (field,value)::sal_github_http.http_header
$$;
CREATE FUNCTION sal_github_http.http_set_curlopt(text,text)
RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
CREATE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE plpgsql AS $$
DECLARE scenario text:=current_setting('sal_test.developer_docs');
 path text:=substring(r.uri from '/contents/([A-Za-z_./]+)[?]ref=[a-f0-9]{40}$');
BEGIN
 IF r.method<>'GET' OR r.uri IS DISTINCT FROM 'https://api.github.com/repos/swapnilmandloi312/my-ai-project/contents/'||
  path||'?ref='||repeat('a',40)
 OR path NOT IN('README.md','CONTRIBUTING.md','docs/RELAY_QUICKSTART.md','docs/WORK_RELAY.md')
 THEN RAISE EXCEPTION 'unexpected provider route: %',r.uri; END IF;
 PERFORM nextval('sal_github_http.fixture_calls');
 IF scenario='404' THEN RETURN QUERY SELECT 404,'{}'; RETURN; END IF;
 IF scenario='nonjson' THEN RETURN QUERY SELECT 200,'not-json'; RETURN; END IF;
 RETURN QUERY SELECT 200,jsonb_build_object(
  'type',CASE WHEN scenario='symlink' THEN 'symlink' ELSE 'file' END,
  'path',CASE WHEN scenario='path-mismatch' THEN 'mismatch' ELSE path END,
  'size',CASE WHEN scenario='large' THEN 140000 ELSE 500 END,
  'sha',CASE WHEN scenario='bad-sha' THEN 'not-a-sha' ELSE repeat('b',40) END,
  'content','raw file content should not enter the manifest')::text;
END $$;

\ir 061_developer_docs_manifest_source.sql
DO $$
DECLARE result jsonb; scenario text; req jsonb:=jsonb_build_object('source_revision',repeat('a',40));
BEGIN
 PERFORM set_config('sal_test.developer_docs','valid',true);
 result:=sal_ops.developer_docs_manifest(req);
 IF result->>'deliverable_type' IS DISTINCT FROM 'developer_docs_manifest'
 OR jsonb_array_length(result->'documents') IS DISTINCT FROM 4
 OR result#>>'{documents,2,path}' IS DISTINCT FROM 'docs/RELAY_QUICKSTART.md'
 OR result#>>'{documents,2,source_url}' IS DISTINCT FROM 'https://github.com/swapnilmandloi312/my-ai-project/blob/'||repeat('a',40)||'/docs/RELAY_QUICKSTART.md'
 OR result::text LIKE '%raw file content%' OR (SELECT last_value FROM sal_github_http.fixture_calls)<>4
 THEN RAISE EXCEPTION 'wrong bounded source result %',result; END IF;
 IF sal_ops.developer_docs_manifest(req||'{"url":"https://example.com"}') IS NOT NULL
 OR sal_ops.developer_docs_manifest('{"source_revision":"main"}') IS NOT NULL
 OR sal_ops.developer_docs_manifest('{"source_revision":null}') IS NOT NULL
 OR sal_ops.developer_docs_manifest('{"source_revision":1234}') IS NOT NULL
 OR (SELECT last_value FROM sal_github_http.fixture_calls)<>4
 THEN RAISE EXCEPTION 'invalid requests reached the provider'; END IF;
 FOREACH scenario IN ARRAY ARRAY['404','nonjson','symlink','path-mismatch','large','bad-sha'] LOOP
  PERFORM set_config('sal_test.developer_docs',scenario,true);
  IF sal_ops.developer_docs_manifest(req) IS NOT NULL
  THEN RAISE EXCEPTION 'accepted invalid provider response %',scenario; END IF;
 END LOOP;
 IF EXISTS(SELECT FROM unnest(ARRAY['anon','authenticated','service_role','sal_job_worker','sal_hourly_worker']) roles(role)
  WHERE has_function_privilege(role,'sal_ops.developer_docs_manifest(jsonb)','execute'))
 THEN RAISE EXCEPTION 'direct invocation unexpectedly granted'; END IF;
END $$;
