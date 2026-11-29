BEGIN;
CREATE TABLE IF NOT EXISTS sal_ops.tasks(
 workspace_id uuid NOT NULL, task_id text NOT NULL, category text NOT NULL, title text NOT NULL,
 priority text NOT NULL, status text NOT NULL, evidence_refs jsonb NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT clock_timestamp(), PRIMARY KEY(workspace_id,task_id)
);
INSERT INTO sal_ops.agent_profiles(category,required_evidence)
SELECT c,ARRAY['snapshot'] FROM unnest(ARRAY['hr_ops','recruiting','legal_ops','procurement','knowledge_ops','product','finance','finance_ops']) c
ON CONFLICT DO NOTHING;
INSERT INTO sal_ops.agent_controls(workspace_id,category,paused)
SELECT '11111111-1111-1111-1111-111111111111',category,false FROM sal_ops.agent_profiles
WHERE category IN ('hr_ops','recruiting','legal_ops','procurement','knowledge_ops','product','finance','finance_ops')
ON CONFLICT(workspace_id,category) DO UPDATE SET paused=false;
UPDATE sal_ops.job_limits SET stopped=false,attempt_limit=attempts_used+8 WHERE workspace_id='11111111-1111-1111-1111-111111111111';
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','aaaaaaaa-0000-0000-0000-000000000001',true);
DO $$ DECLARE ids uuid[]; BEGIN
 SELECT array_agg(public.sal_submit_evidence_job('test-workspace',category,'department-ci-'||category,'{"snapshot":"workspace"}'))
 INTO ids FROM unnest(ARRAY['hr_ops','recruiting','legal_ops','procurement','knowledge_ops','product','finance','finance_ops']) category;
 PERFORM public.sal_approve_readonly_evidence_batch('test-workspace',ids);
END $$;
RESET ROLE;
SET SESSION AUTHORIZATION sal_hourly_worker;
DO $$ DECLARE j jsonb; payload jsonb; kinds text[]:=ARRAY[]::text[]; BEGIN
 FOR i IN 1..8 LOOP
  j:=sal_ops.claim_operations_evidence_job();
  IF j IS NULL THEN RAISE EXCEPTION 'department claim missing'; END IF;
  payload:=sal_ops.operations_evidence((j->>'id')::uuid,(j->>'lease_id')::uuid);
  IF payload->>'kind' IS NULL OR payload->>'kind'=ANY(kinds) THEN RAISE EXCEPTION 'distinct department artifact missing'; END IF;
  kinds:=array_append(kinds,payload->>'kind');
  IF NOT sal_ops.finish_evidence_job((j->>'id')::uuid,(j->>'lease_id')::uuid,
   jsonb_build_object('category',j->>'category','tool','workspace_operations','kind','evidence_review','requires_review',true,'recorded_evidence',j->'evidence','source_evidence',payload))
  THEN RAISE EXCEPTION 'department completion rejected'; END IF;
 END LOOP;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
