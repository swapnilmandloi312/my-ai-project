-- Disposable GitHub API fixtures. Exercise the production verifier after a real claim and finish.
BEGIN;
CREATE TEMP TABLE docs_api(path text PRIMARY KEY, payload jsonb NOT NULL);
CREATE OR REPLACE FUNCTION sal_ops.docs_verifier_github_json(p_path text) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT payload FROM pg_temp.docs_api WHERE path=p_path
$$;
INSERT INTO docs_api VALUES
 ('/actions/runs/321/attempts/1',jsonb_build_object('id',321,'run_attempt',1,'event','workflow_dispatch',
 'head_branch','main','path','.github/workflows/hourly-scoped-worker.yml','status','completed','conclusion','success',
 'repository','{"full_name":"swapnilmandloi312/my-ai-project"}'::jsonb,
 'head_repository','{"full_name":"swapnilmandloi312/my-ai-project"}'::jsonb,'head_sha',repeat('c',40),
 'run_started_at',now()-interval '1 minute','updated_at',now()+interval '1 minute')),
 ('/git/commits/'||repeat('a',40),jsonb_build_object('sha',repeat('a',40),'tree',jsonb_build_object('sha',repeat('b',40))));
INSERT INTO docs_api
 SELECT '/git/trees/'||tree_sha,jsonb_build_object('sha',tree_sha,'truncated',false,'tree',jsonb_agg(entry))
 FROM (SELECT CASE WHEN i<=3 THEN repeat('b',40) ELSE repeat('d',40) END tree_sha,
 jsonb_build_object('path',name,'type',CASE WHEN i=3 THEN 'tree' ELSE 'blob' END,
 'mode',CASE WHEN i=3 THEN '040000' ELSE '100644' END,
 'sha',CASE WHEN i=3 THEN repeat('d',40) ELSE repeat('e',40) END,'size',500) entry
 FROM unnest(ARRAY['README.md','CONTRIBUTING.md','docs','RELAY_QUICKSTART.md','WORK_RELAY.md'])
 WITH ORDINALITY AS names(name,i)) v GROUP BY tree_sha;
UPDATE sal_ops.job_limits SET stopped=false,attempts_used=0,attempt_limit=4
 WHERE workspace_id='11111111-1111-1111-1111-111111111111';
INSERT INTO sal_ops.agent_profiles(category,required_evidence)
 VALUES('developer_relations',ARRAY['source_revision']) ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
 VALUES('11111111-1111-1111-1111-111111111111','developer_relations',false)
 ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
INSERT INTO sal_ops.jobs(workspace_id,category,request_key,requested_by,approved_by,evidence,delivery_tool,state)
 VALUES('11111111-1111-1111-1111-111111111111','developer_relations','docs-verifier-test',
 'aaaaaaaa-0000-0000-0000-000000000001','aaaaaaaa-0000-0000-0000-000000000001',
 jsonb_build_object('source_revision',repeat('a',40)),'developer_docs_manifest','queued');
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$
DECLARE job jsonb:=sal_ops.claim_hosted_developer_docs_evidence('321:1'); artifact jsonb;
BEGIN
 SELECT jsonb_build_object('deliverable_type','developer_docs_manifest','source_revision',repeat('a',40),
 'repository','swapnilmandloi312/my-ai-project','documents',jsonb_agg(jsonb_build_object('path',path,
 'blob_sha',repeat('e',40),'size_bytes',500,'source_url','https://github.com/swapnilmandloi312/my-ai-project/blob/'||
 repeat('a',40)||'/'||path) ORDER BY i)) INTO artifact
 FROM unnest(ARRAY['README.md','CONTRIBUTING.md','docs/RELAY_QUICKSTART.md','docs/WORK_RELAY.md'])
 WITH ORDINALITY AS names(path,i);
 IF job IS NULL OR NOT sal_ops.finish_evidence_job((job->>'id')::uuid,(job->>'lease_id')::uuid,
 jsonb_build_object('category',job->>'category','tool',job->>'tool','kind','evidence_review','requires_review',true,
 'recorded_evidence',job->'evidence','source_evidence',artifact)) THEN RAISE EXCEPTION 'fixture finish failed'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
DO $$
DECLARE artifact jsonb; key text; i int;
BEGIN
 IF sal_ops.verify_hosted_developer_docs('test-workspace')->>'verified_one_time'<>'0'
 THEN RAISE EXCEPTION 'manual workflow credited'; END IF;
 UPDATE pg_temp.docs_api SET payload=jsonb_set(payload,'{event}','"schedule"') WHERE path LIKE '/actions/%';
 SELECT d.body->'source_evidence' INTO STRICT artifact FROM sal_ops.agent_deliverables d JOIN sal_ops.jobs j
 ON (j.workspace_id,j.id)=(d.workspace_id,d.job_id) WHERE j.request_key='docs-verifier-test';
 FOR i IN 0..3 LOOP
  FOREACH key IN ARRAY ARRAY['blob_sha','size_bytes'] LOOP
   IF sal_ops.docs_manifest_matches_git(repeat('a',40),jsonb_set(artifact,ARRAY['documents',i::text,key],
      CASE WHEN key='size_bytes' THEN '501'::jsonb ELSE to_jsonb(repeat('f',40)) END))
   THEN RAISE EXCEPTION 'corrupt document % % accepted',i,key; END IF;
  END LOOP;
 END LOOP;
 IF sal_ops.verify_hosted_developer_docs('test-workspace')->>'verified_one_time'<>'1'
 THEN RAISE EXCEPTION 'valid scheduled one-time evidence rejected'; END IF;
 IF sal_ops.verify_hosted_developer_docs('test-workspace')->>'verified_one_time'<>'0'
 OR EXISTS(SELECT FROM sal_ops.verified_scheduled_evidence WHERE run_id='321:1')
 THEN RAISE EXCEPTION 'duplicate or recurring credit'; END IF;
END $$;
ROLLBACK;
