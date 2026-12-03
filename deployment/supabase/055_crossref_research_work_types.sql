BEGIN;

-- Crossref assigns DOIs to figures as well as articles. Use the authoritative
-- work type and keep source discovery separate from independent content review.
CREATE FUNCTION sal_ops.crossref_research_candidates(p_items jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'doi',x->>'DOI','title',left(x->'title'->>0,250),
   'published',x->'published'->'date-parts','work_type',x->>'type',
   'review_status','metadata_only') ORDER BY n),'[]'::jsonb)
 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_items)='array' THEN p_items ELSE '[]'::jsonb END)
      WITH ORDINALITY r(x,n)
 WHERE n<=4
 AND x->>'type' IN ('journal-article','proceedings-article','posted-content')
 AND x->>'DOI'~* '^10[.][0-9]{4,9}/[-._/0-9a-z]{1,152}$'
 AND x->>'DOI' !~ '(^|/)[.]{1,2}(/|$)'
 AND jsonb_typeof(x->'title'->0)='string'
 AND btrim(x->'title'->>0)<>''
$$;
REVOKE ALL ON FUNCTION sal_ops.crossref_research_candidates(jsonb)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE OR REPLACE FUNCTION sal_ops.collect_daily_opportunity_evidence(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; stamp timestamptz:=clock_timestamp(); day_key text; report_key text; topic text; url_topic text;
 response record; payload jsonb; research jsonb; grants jsonb; compute jsonb; commercial jsonb; report jsonb;
 selected_doi text; new_tasks int:=0; existing jsonb;
 headers sal_github_http.http_header[]:=ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Research')];
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 IF NOT EXISTS(SELECT FROM sal_ops.job_limits WHERE workspace_id=w AND NOT stopped)
 OR NOT EXISTS(SELECT FROM sal_ops.spend_limits WHERE workspace_id=w
  AND cap_microusd=0 AND reserved_microusd=0 AND settled_microusd=0)
 THEN RETURN jsonb_build_object('status','blocked'); END IF;
 day_key:=to_char(stamp AT TIME ZONE 'Asia/Kolkata','YYYY-MM-DD');
 report_key:='company-opportunities-'||day_key;
 PERFORM pg_advisory_xact_lock(hashtextextended('sal_opportunity:'||w::text||':'||day_key,0));
 SELECT summary INTO existing FROM sal_ops.run_reports WHERE workspace_id=w AND source='database_cron' AND run_id=report_key;
 IF FOUND THEN RETURN existing; END IF;
 topic:=(ARRAY['LLM agent reliability evaluation','adaptive model inference efficiency','workflow automation benchmark'])
  [1+mod((day_key::date-date '2026-12-02'+3000),3)];
 url_topic:=replace(topic,' ','%20');
 PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','4000');
 BEGIN
  SELECT * INTO response FROM sal_github_http.http(('GET','https://api.crossref.org/works?query.bibliographic='||
   url_topic||'&rows=4&sort=relevance&select=DOI,title,published,type',headers,NULL,NULL)::sal_github_http.http_request);
  IF response.status=200 THEN
   payload:=response.content::jsonb;
   IF jsonb_typeof(payload->'message'->'items')='array' THEN
    research:=sal_ops.crossref_research_candidates(payload->'message'->'items');
   END IF;
  END IF;
 EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN research:=NULL;
 END;
 BEGIN
  SELECT * INTO response FROM sal_github_http.http(('POST','https://api.grants.gov/v1/api/search2',headers,
   'application/json','{"keyword":"artificial intelligence","oppStatuses":"posted","rows":4}')::sal_github_http.http_request);
  IF response.status=200 THEN
   payload:=response.content::jsonb;
   IF payload->>'errorcode'='0' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',x->>'id','title',left(x->>'title',250),'agency',left(x->>'agencyName',160),
     'closes',left(x->>'closeDate',30),'eligibility','unverified') ORDER BY n),'[]'::jsonb) INTO grants
    FROM jsonb_array_elements(payload->'data'->'oppHits') WITH ORDINALITY r(x,n)
    WHERE n<=4 AND x->>'id'~'^[0-9]{1,12}$' AND x->>'oppStatus'='posted';
   END IF;
  END IF;
 EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN grants:=NULL;
 END;
 BEGIN
  SELECT * INTO response FROM sal_github_http.http(('GET','https://huggingface.co/docs/hub/spaces-zerogpu',
   headers,NULL,NULL)::sal_github_http.http_request);
  IF response.status=200 AND response.content ILIKE '%available to use for free%' THEN
   compute:=jsonb_build_object('provider','Hugging Face','url','https://huggingface.co/docs/hub/spaces-zerogpu',
    'scope','Use existing public ZeroGPU Spaces within free quota','verified_quota',NULL,'paid_capacity_enabled',false);
  END IF;
 EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN compute:=NULL;
 END;
 BEGIN
  SELECT * INTO response FROM sal_github_http.http(('GET',
   'https://hn.algolia.com/api/v1/search?query=AI%20workflow%20automation&tags=story&hitsPerPage=4',
   headers,NULL,NULL)::sal_github_http.http_request);
  IF response.status=200 THEN
   payload:=response.content::jsonb;
   SELECT coalesce(jsonb_agg(jsonb_build_object('discussion_id',x->>'objectID','title',left(x->>'title',200),
    'url','https://news.ycombinator.com/item?id='||(x->>'objectID'),'confidence','public discussion only') ORDER BY n),'[]'::jsonb)
   INTO commercial FROM jsonb_array_elements(payload->'hits') WITH ORDINALITY r(x,n)
   WHERE n<=4 AND x->>'objectID'~'^[0-9]{1,12}$';
  END IF;
 EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN commercial:=NULL;
 END;
 SELECT x->>'doi' INTO selected_doi FROM jsonb_array_elements(coalesce(research,'[]'::jsonb)) x
 WHERE NOT EXISTS(SELECT FROM sal_ops.tasks t WHERE t.workspace_id=w AND t.task_id='ceo-research-doi-'||md5(lower(x->>'doi'))) LIMIT 1;
 IF selected_doi IS NOT NULL AND EXISTS(SELECT FROM sal_ops.agent_profiles WHERE category='research')
 AND (SELECT count(*) FROM sal_ops.tasks WHERE workspace_id=w AND task_id LIKE 'ceo-research-doi-%' AND status IN ('pending','in_progress','blocked'))<7 THEN
  INSERT INTO sal_ops.tasks(workspace_id,task_id,category,title,priority,status,evidence_refs)
  VALUES(w,'ceo-research-doi-'||md5(lower(selected_doi)),'research',
   'Review one source and propose a reproducible evaluation for '||topic,'P2','pending',
   jsonb_build_array('https://doi.org/'||selected_doi))
  ON CONFLICT(workspace_id,task_id) DO NOTHING;
  GET DIAGNOSTICS new_tasks=ROW_COUNT;
 END IF;
 report:=jsonb_build_object('kind','daily_opportunity_discovery','day_ist',day_key,'topic',topic,
  'crossref_candidates',research,'crossref_review_scope','Bibliographic metadata only. Review the full work and methods before relying on findings.','grants_gov_candidates',grants,'free_compute_candidate',compute,
  'public_commercial_discussions',commercial,'new_research_tasks',new_tasks,'observed_at',stamp);
 INSERT INTO sal_ops.run_reports(workspace_id,source,run_id,category,status,scope,summary,observed_at,completed_at)
 VALUES(w,'database_cron',report_key,NULL,
  CASE WHEN research IS NULL OR grants IS NULL OR compute IS NULL OR commercial IS NULL THEN 'partial' ELSE 'success' END,
  'actual_operations',report,stamp,clock_timestamp());
 RETURN report;
END $$;
REVOKE ALL ON FUNCTION sal_ops.collect_daily_opportunity_evidence(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
