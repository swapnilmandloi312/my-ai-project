BEGIN;

-- Owner-only verifier. Requests use fixed GitHub endpoints. Git tree entries
-- provide independent blob identities and sizes for the Contents-based adapter.
CREATE FUNCTION sal_ops.docs_verifier_github_json(p_path text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE reply record;
BEGIN
 IF p_path IS NULL OR p_path !~ '^(/actions/runs/[1-9][0-9]{0,19}/attempts/[1-9][0-9]{0,5}|/git/(commits|trees)/[0-9a-f]{40})$'
 THEN RETURN NULL; END IF;
 SELECT * INTO reply FROM sal_github_http.http(('GET',
  'https://api.github.com/repos/swapnilmandloi312/my-ai-project'||p_path,
  ARRAY[sal_github_http.http_header('User-Agent','Swapnil-AI-Labs-Production-Verifier')],NULL,NULL)::sal_github_http.http_request);
 IF reply.status IS DISTINCT FROM 200 OR octet_length(reply.content)>524288 THEN RETURN NULL; END IF;
 RETURN reply.content::jsonb;
END $$;

CREATE FUNCTION sal_ops.docs_manifest_matches_git(p_revision text,p_artifact jsonb) RETURNS boolean
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE commit_data jsonb; tree jsonb; root_tree jsonb; docs_tree jsonb; tree_sha text; entry jsonb;
 path text; expected jsonb:='[]'; repository constant text:='swapnilmandloi312/my-ai-project';
BEGIN
 IF (p_revision ~ '^[a-f0-9]{40}$') IS DISTINCT FROM true
 OR p_artifact->>'source_revision' IS DISTINCT FROM p_revision
 OR p_artifact->>'repository' IS DISTINCT FROM repository
 OR p_artifact->>'deliverable_type' IS DISTINCT FROM 'developer_docs_manifest'
 THEN RETURN false; END IF;

 commit_data:=sal_ops.docs_verifier_github_json('/git/commits/'||p_revision);
 IF commit_data->>'sha' IS DISTINCT FROM p_revision THEN RETURN false; END IF;
 tree_sha:=commit_data->'tree'->>'sha';
 FOR depth IN 0..1 LOOP
  IF (tree_sha ~ '^[0-9a-f]{40}$') IS DISTINCT FROM true THEN RETURN false; END IF;
  tree:=sal_ops.docs_verifier_github_json('/git/trees/'||tree_sha);
  IF tree->>'sha' IS DISTINCT FROM tree_sha OR tree->'truncated' IS DISTINCT FROM 'false'::jsonb
  OR jsonb_typeof(tree->'tree') IS DISTINCT FROM 'array' THEN RETURN false; END IF;
  IF depth=0 THEN
   root_tree:=tree->'tree';
   SELECT value->>'sha' INTO tree_sha FROM jsonb_array_elements(root_tree)
    WHERE value @> '{"path":"docs","type":"tree","mode":"040000"}';
  ELSE docs_tree:=tree->'tree'; END IF;
 END LOOP;
 FOREACH path IN ARRAY ARRAY['README.md','CONTRIBUTING.md','docs/RELAY_QUICKSTART.md','docs/WORK_RELAY.md'] LOOP
  SELECT value INTO entry FROM jsonb_array_elements(
   CASE WHEN starts_with(path,'docs/') THEN docs_tree ELSE root_tree END)
   WHERE value->>'path'=regexp_replace(path,'^docs/','')
    AND value->>'type'='blob' AND value->>'mode' IN ('100644','100755');
  IF (entry->>'sha' ~ '^[0-9a-f]{40}$') IS DISTINCT FROM true
  OR jsonb_typeof(entry->'size') IS DISTINCT FROM 'number'
  OR (entry->>'size' ~ '^[1-9][0-9]{0,5}$') IS DISTINCT FROM true THEN RETURN false; END IF;
  IF (entry->>'size')::int>131072 THEN RETURN false; END IF;
  expected:=expected||jsonb_build_array(jsonb_build_object('path',path,'blob_sha',entry->>'sha',
   'size_bytes',entry->'size','source_url','https://github.com/'||repository||'/blob/'||p_revision||'/'||path));
 END LOOP;
 RETURN (p_artifact->'documents') IS NOT DISTINCT FROM expected;
END $$;

CREATE FUNCTION sal_ops.verify_hosted_developer_docs(p_slug text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; c record; run jsonb; written int; accepted int:=0; considered int:=0;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 PERFORM sal_github_http.http_set_curlopt('CURLOPT_TIMEOUT_MS','2500');
 FOR c IN SELECT j.id,j.evidence->>'source_revision' revision,d.body->'source_evidence' artifact,
  d.commit_lease,d.stored_at,e.recorded_at,e.detail->>'run' run_key
 FROM sal_ops.jobs j JOIN sal_ops.agent_deliverables d ON (d.workspace_id,d.job_id,d.category,d.tool)=
  (j.workspace_id,j.id,j.category,j.delivery_tool)
 JOIN sal_ops.job_events e ON (e.workspace_id,e.job_id)=(j.workspace_id,j.id)
  AND e.event='hosted_developer_docs_claim' AND e.detail->>'lease'=d.commit_lease::text
  AND e.detail->'attempt'=to_jsonb(j.attempts) AND e.detail->'source_revision'=j.evidence->'source_revision'
 WHERE j.workspace_id=w AND j.state='succeeded' AND j.service_policy_id IS NULL AND j.approved_by IS NOT NULL
  AND sal_ops.is_developer_docs_request(j.category,j.delivery_tool,j.evidence)
  AND d.body->'recorded_evidence'=j.evidence AND d.stored_at>clock_timestamp()-interval '72 hours'
  AND e.detail->>'run' ~ '^[1-9][0-9]{0,19}:[1-9][0-9]{0,5}$'
  AND NOT EXISTS(SELECT FROM sal_ops.run_reports r WHERE r.workspace_id=w AND r.source='database_cron'
      AND r.run_id='hosted-docs-'||(e.detail->>'run'))
 ORDER BY d.stored_at DESC,j.id LIMIT 3 LOOP
  considered:=considered+1;
  BEGIN
   run:=sal_ops.docs_verifier_github_json('/actions/runs/'||split_part(c.run_key,':',1)||'/attempts/'||split_part(c.run_key,':',2));
   IF (run->>'id',run->>'run_attempt',run->>'event',run->>'head_branch',run->>'path',
       run->>'status',run->>'conclusion',run->'repository'->>'full_name',run->'head_repository'->>'full_name')
      IS DISTINCT FROM (split_part(c.run_key,':',1),split_part(c.run_key,':',2),'schedule'::text,'main'::text,
       '.github/workflows/hourly-scoped-worker.yml'::text,'completed'::text,'success'::text,
       'swapnilmandloi312/my-ai-project'::text,'swapnilmandloi312/my-ai-project'::text)
    OR (run->>'head_sha' ~ '^[a-f0-9]{40}$') IS DISTINCT FROM true
    OR (c.recorded_at BETWEEN (run->>'run_started_at')::timestamptz AND c.stored_at
        AND c.stored_at<=(run->>'updated_at')::timestamptz) IS DISTINCT FROM true
   THEN CONTINUE; END IF;
   IF NOT sal_ops.docs_manifest_matches_git(c.revision,c.artifact) THEN CONTINUE; END IF;
   INSERT INTO sal_ops.run_reports(workspace_id,source,run_id,category,status,scope,summary,observed_at,completed_at)
   VALUES(w,'database_cron','hosted-docs-'||c.run_key,'developer_relations','success','actual_operations',
    jsonb_build_object('kind','verified_hosted_one_time_docs','job_id',c.id,'lease',c.commit_lease,
      'run',c.run_key,'workflow_head',run->>'head_sha','source_revision',c.revision,
      'documents',c.artifact->'documents','recurring_acceptance',false),c.stored_at,clock_timestamp())
   ON CONFLICT(workspace_id,source,run_id) DO NOTHING;
   GET DIAGNOSTICS written=ROW_COUNT;
   accepted:=accepted+written;
  EXCEPTION WHEN data_exception OR external_routine_exception OR SQLSTATE 'XX000' THEN CONTINUE;
  END;
 END LOOP;
 RETURN jsonb_build_object('considered',considered,'verified_one_time',accepted);
END $$;

REVOKE ALL ON FUNCTION sal_ops.docs_verifier_github_json(text),sal_ops.docs_manifest_matches_git(text,jsonb),
 sal_ops.verify_hosted_developer_docs(text) FROM PUBLIC,anon,authenticated,service_role,sal_job_worker,sal_hourly_worker;

-- The existing operating cycle keeps its recurring rollout and planner semantics.
CREATE OR REPLACE FUNCTION sal_ops.run_company_operating_cycle(p_slug text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE w uuid; stamp timestamptz:=clock_timestamp(); verification jsonb; rollout jsonb; work jsonb; report jsonb;
BEGIN
 SELECT id INTO STRICT w FROM sal_ops.workspaces WHERE slug=p_slug;
 verification:=sal_ops.verify_hosted_activation(p_slug);
 rollout:=sal_ops.advance_production_activation(p_slug);
 work:=sal_ops.plan_company_work(p_slug);
 report:=jsonb_build_object('kind','company_operating_cycle','verification',verification,'rollout',rollout,'planning',work,
  'hosted_developer_docs',sal_ops.verify_hosted_developer_docs(p_slug));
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
