BEGIN;
CREATE SCHEMA sal_github_http;
REVOKE ALL ON SCHEMA sal_github_http
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
CREATE EXTENSION http WITH SCHEMA sal_github_http;

CREATE FUNCTION sal_ops.verify_hosted_activation(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog
AS $$
DECLARE w uuid; c record; reply record; run jsonb; source jsonb; paths jsonb; test_paths jsonb;
 accepted int:=0; deferred int:=0; considered int:=0;
 base constant text:='https://api.github.com/repos/swapnilmandloi312/my-ai-project';
BEGIN
 PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','2500');
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 FOR c IN
  SELECT DISTINCT ON (j.id) j.id,j.category,j.evidence->>'source_revision' revision,
   e.detail->>'run' run_key,e.recorded_at,d.stored_at,d.body->'source_evidence' artifact
  FROM sal_ops.jobs j
  JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id)=(j.workspace_id,j.id)
  JOIN sal_ops.job_events e ON (e.workspace_id,e.job_id)=(j.workspace_id,j.id)
   AND e.event='hosted_evidence_claim' AND e.detail->>'lease'=d.commit_lease::text
  WHERE j.workspace_id=w AND j.state='succeeded' AND j.service_policy_id IS NOT NULL
   AND j.delivery_tool='git_revision' AND j.evidence->>'source_revision' ~ '^[a-f0-9]{40}$'
   AND e.detail->>'event'='schedule' AND e.detail->>'run' ~ '^[0-9]{1,20}:[0-9]{1,6}$'
   AND d.stored_at>clock_timestamp()-interval '72 hours'
   AND NOT EXISTS(SELECT FROM sal_ops.verified_scheduled_evidence v WHERE v.workspace_id=w AND v.job_id=j.id)
  ORDER BY j.id,e.id DESC LIMIT 6
 LOOP
  considered:=considered+1;
  BEGIN
   SELECT * INTO reply FROM sal_github_http.http(('GET',base||'/actions/runs/'||
    split_part(c.run_key,':',1)||'/attempts/'||split_part(c.run_key,':',2),
    ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Production-Verifier')],NULL,NULL)::sal_github_http.http_request);
   IF reply.status<>200 THEN deferred:=deferred+1; CONTINUE; END IF;
   run:=reply.content::jsonb;
   IF (run->>'id',run->>'run_attempt',run->>'event',run->>'head_branch',run->>'path',run->>'status',run->>'conclusion',
       run->'repository'->>'full_name') IS DISTINCT FROM
      (split_part(c.run_key,':',1),split_part(c.run_key,':',2),'schedule'::text,'main'::text,
       '.github/workflows/hourly-scoped-worker.yml'::text,'completed'::text,'success'::text,'swapnilmandloi312/my-ai-project'::text)
     OR NOT coalesce(c.recorded_at BETWEEN (run->>'run_started_at')::timestamptz AND (run->>'updated_at')::timestamptz,false)
     OR NOT coalesce(c.stored_at BETWEEN c.recorded_at AND (run->>'updated_at')::timestamptz,false)
   THEN deferred:=deferred+1; CONTINUE; END IF;

   SELECT * INTO reply FROM sal_github_http.http(('GET',base||'/commits/'||c.revision||'?per_page=30',
    ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Production-Verifier')],NULL,NULL)::sal_github_http.http_request);
   IF reply.status<>200 THEN deferred:=deferred+1; CONTINUE; END IF;
   source:=reply.content::jsonb;
   IF source->>'sha' IS DISTINCT FROM c.revision OR jsonb_typeof(source->'files') IS DISTINCT FROM 'array'
      OR c.artifact->>'repository' IS DISTINCT FROM 'swapnilmandloi312/my-ai-project'
      OR c.artifact->>'source_url' IS DISTINCT FROM 'https://github.com/swapnilmandloi312/my-ai-project/commit/'||c.revision
      OR c.artifact->>'commit' IS DISTINCT FROM c.revision OR c.artifact->>'deliverable_type' IS NULL
   THEN deferred:=deferred+1; CONTINUE; END IF;

   SELECT coalesce(jsonb_agg(f->'filename' ORDER BY position),'[]'::jsonb) INTO paths
   FROM jsonb_array_elements(source->'files') WITH ORDINALITY x(f,position) WHERE position<=30;

   IF c.category='engineering' AND (c.artifact->'changed_paths' IS DISTINCT FROM paths
    OR c.artifact->'line_changes' IS DISTINCT FROM jsonb_build_object('additions',source->'stats'->'additions','deletions',source->'stats'->'deletions'))
   THEN deferred:=deferred+1; CONTINUE; END IF;
   IF c.category='quality' THEN
    SELECT coalesce(jsonb_agg(f ORDER BY position),'[]'::jsonb) INTO test_paths
    FROM jsonb_array_elements_text(paths) WITH ORDINALITY x(f,position)
    WHERE f~'(^|/)test_[^/]*$|(_test\.py|-test\.mjs|\.test\.js)$|(^|/)tests/';
    IF c.artifact->'changed_test_paths' IS DISTINCT FROM test_paths
     OR c.artifact->'other_paths_reviewed' IS DISTINCT FROM to_jsonb(jsonb_array_length(paths)-jsonb_array_length(test_paths))
    THEN deferred:=deferred+1; CONTINUE; END IF;
   END IF;
   IF EXISTS (
    SELECT FROM jsonb_each(c.artifact) a(k,v)
    CROSS JOIN LATERAL jsonb_array_elements_text(CASE WHEN jsonb_typeof(a.v)='array' AND a.k~'paths$' THEN a.v ELSE '[]'::jsonb END) x(path)
    WHERE NOT paths ? x.path
   ) THEN deferred:=deferred+1; CONTINUE; END IF;
   IF sal_ops.record_verified_scheduled_evidence(p_slug,c.id,c.run_key) THEN accepted:=accepted+1; END IF;
  EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN
   deferred:=deferred+1;
  END;
 END LOOP;
 RETURN jsonb_build_object('considered',considered,'accepted',accepted,'deferred',deferred);
END $$;
REVOKE ALL ON FUNCTION sal_ops.verify_hosted_activation(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

CREATE FUNCTION sal_ops.run_company_operating_cycle(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; stamp timestamptz:=clock_timestamp(); verification jsonb; rollout jsonb; work jsonb; report jsonb;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 verification:=sal_ops.verify_hosted_activation(p_slug);
 rollout:=sal_ops.advance_production_activation(p_slug);
 work:=sal_ops.plan_company_work(p_slug);
 report:=jsonb_build_object('kind','company_operating_cycle','verification',verification,'rollout',rollout,'planning',work);
 INSERT INTO sal_ops.run_reports(workspace_id,source,run_id,category,status,scope,summary,observed_at,completed_at)
 VALUES(w,'database_cron','company-operating-'||to_char(stamp AT TIME ZONE 'UTC','YYYYMMDD-HH24'),
 NULL,CASE WHEN rollout->>'status'='blocked' THEN 'blocked'
 WHEN (verification->>'deferred')::int>0 THEN 'partial' ELSE 'success' END,'actual_operations',report,stamp,clock_timestamp())
 ON CONFLICT(workspace_id,source,run_id) DO NOTHING;
 RETURN report;
END $$;
REVOKE ALL ON FUNCTION sal_ops.run_company_operating_cycle(text)
 FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;
COMMIT;
