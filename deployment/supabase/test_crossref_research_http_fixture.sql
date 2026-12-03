CREATE SCHEMA sal_github_http;
CREATE TYPE sal_github_http.http_header AS (field text,value text);
CREATE TYPE sal_github_http.http_request AS
 (method text,uri text,headers sal_github_http.http_header[],content_type text,content text);
CREATE FUNCTION sal_github_http.http_header(field text,value text)
RETURNS sal_github_http.http_header LANGUAGE sql AS $$
 SELECT (field,value)::sal_github_http.http_header
$$;
CREATE FUNCTION sal_github_http.http_set_curlopt(text,text)
RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
CREATE FUNCTION sal_github_http.http(r sal_github_http.http_request)
RETURNS TABLE(status int,content text) LANGUAGE sql AS $$
 SELECT CASE WHEN r.uri LIKE 'https://api.crossref.org/%&select=DOI,title,published,type' THEN 200 ELSE 503 END,
 '{"message":{"items":[{"DOI":"10.7717/peerj-cs.3719/fig-3","type":"component","title":["Figure"]},{"DOI":"10.1234/accepted","type":"journal-article","title":["Candidate article"]}]}}'
$$;
